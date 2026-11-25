# Baton

*Never be the reason someone is waiting.*

A macOS menu-bar partner for your workday. It links GitHub and Jira and tells you what to do, in order:

| Section | What's in it |
|---|---|
| **Do now** | Your PRs **ready to merge** (approved, all checks passed, no conflicts) with a one-click **Merge…**. Your PRs with failing checks, conflicts or changes requested. PRs **waiting on your review**, oldest first, plus re-reviews when new commits land after your review. **Unanswered in Slack**: DMs and @-mentions you haven't replied or reacted to (optional, see below). |
| **My tickets** | Your Jira issues in **In Progress** and **To Do** (every status in Jira's To Do category, plus "In Progress") — review/QA statuses are left out. In progress first, then the top 5 to-dos by priority and due date, each with its status chip. To-dos get a **Start…** button. Pick other statuses in **Settings → Jira statuses to show**. |
| **Done — move it** | Tickets that are behind the code: a PR merged but the ticket isn't Done, or you opened a PR but the ticket is still To Do. **Move…** shows the ticket's real transitions and pre-selects the right one. |
| **Waiting on others** | Your PRs pending review, with how long they've waited. |

**Up next** at the top is the single next best action ("Merge web#1412", "Review ana's PR · waiting 2d") with its button. The menu-bar icon shows how many things need you; it turns green when a PR is ready to merge and orange when a review has waited over two days or a ticket is past due.

Keyboard: **↑/↓** select, **⏎** opens, **⌘⏎** runs the primary action (Merge still asks to confirm; a ticket move always needs a menu choice), **Esc** clears the selection, **⌘R** refreshes.

PRs are linked to tickets by the Jira key (`QL-2043`) in the PR title, description or branch. Only your real Jira project keys count, so `UTF-8` isn't a ticket.

A **morning brief** notification arrives once a day ("3 to do now · 5 for later today · 2 tickets to move"), with a **Copy standup** button. Nothing is merged, moved, created or posted without your click and confirmation.

### Start work
**Start…** on a to-do (or, on hover, an In Progress ticket with no open PR) opens a sheet with an editable branch name — `<prefix>/ql-2043-short-summary`, at most ~50 characters — the repo (**Settings → Start work**, default `quilthealth/platform`) and its default branch. The prefix is the most common one in your PR branches (override it in Settings). **Create branch** then:
1. creates the branch on GitHub from the default branch (if it already exists, Baton says so and carries on);
2. if **Move to In Progress** is checked, moves the ticket to the status named "In Progress" (or the first in-progress status that isn't a review step);
3. copies `git fetch origin && git switch <branch>` to the clipboard.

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

## Run
```bash
swift test
scripts/bundle.sh --install && open /Applications/Baton.app
```
Then in **Settings…**:
- **GitHub** uses your `gh` login by default (no token to paste), limited to the orgs you list (default `quilthealth`).
- **Jira** needs your site, email and an [API token](https://id.atlassian.com/manage-profile/security/api-tokens).
- **Slack** (optional) needs a user token from an internal Slack app you create:
  1. [api.slack.com/apps](https://api.slack.com/apps) → **Create New App → From scratch**, name it "Baton", pick your workspace. It stays internal; nothing is published.
  2. **OAuth & Permissions → User Token Scopes**: `search:read`, `im:read`, `im:history`, `mpim:read`, `mpim:history`, `channels:history`, `groups:history`, `users:read`, `reactions:read` — plus `chat:write` only if you want to post your standup.
  3. **Install to Workspace** (an admin may need to approve), copy the **User OAuth Token** (`xoxp-…`), paste it in **Settings → Slack**, and click **Test** ("Connected as … in …").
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
