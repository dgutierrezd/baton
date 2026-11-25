# Baton

*Never be the reason someone is waiting.*

A macOS menu-bar partner for your workday. It links GitHub and Jira and tells you what to do, in order:

| Section | What's in it |
|---|---|
| **Do now** | Your PRs **ready to merge** (approved, all checks passed, no conflicts) with a one-click **Merge…**. Your PRs with failing checks, conflicts or changes requested. PRs **waiting on your review**, oldest first, plus re-reviews when new commits land after your review. |
| **My tickets** | Your Jira issues in **In Progress** and **To Do** (every status in Jira's To Do category, plus "In Progress") — review/QA statuses are left out. In progress first, then the top 5 to-dos by priority and due date, each with its status chip. Pick other statuses in **Settings → Jira statuses to show**. |
| **Done — move it** | Tickets that are behind the code: a PR merged but the ticket isn't Done, or you opened a PR but the ticket is still To Do. **Move…** shows the ticket's real transitions and pre-selects the right one. |
| **Waiting on others** | Your PRs pending review, with how long they've waited. |

**Up next** at the top is the single next best action ("Merge web#1412", "Review ana's PR · waiting 2d") with its button. The menu-bar icon shows how many things need you; it turns green when a PR is ready to merge and orange when a review has waited over two days or a ticket is past due.

Keyboard: **↑/↓** select, **⏎** opens, **⌘⏎** runs the primary action (Merge still asks to confirm; a ticket move always needs a menu choice), **Esc** clears the selection, **⌘R** refreshes.

PRs are linked to tickets by the Jira key (`QL-2043`) in the PR title, description or branch. Only your real Jira project keys count, so `UTF-8` isn't a ticket.

A **morning brief** notification arrives once a day ("3 to do now · 5 for later today · 2 tickets to move"). Nothing is merged or moved without your click and confirmation.

## Run
```bash
swift test
scripts/bundle.sh --install && open /Applications/Baton.app
```
Then in **Settings…**:
- **GitHub** uses your `gh` login by default (no token to paste), limited to the orgs you list (default `quilthealth`).
- **Jira** needs your site, email and an [API token](https://id.atlassian.com/manage-profile/security/api-tokens).

Tokens are stored in the macOS Keychain. Baton talks only to GitHub and Jira, directly from your Mac.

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
Slack (the messages you haven't answered), nudging reviewers, PR pre-review, and a standup written from what you actually did.
