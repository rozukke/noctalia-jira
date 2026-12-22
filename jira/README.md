# Jira

Manage your assigned Jira tickets in a list or drag-and-drop Kanban board panel, backed by `jira-cli`.

## Plugin

| Field | Value |
| --- | --- |
| ID | `rozukke/jira` |
| Service | `rozukke/jira:sync` |
| Bar widget | `rozukke/jira:counter` |
| Panel | `rozukke/jira:main` |

## Usage

- Add `rozukke/jira:counter` to a bar to show your assigned ticket count and status breakdown tooltip.
- Left-click the bar widget (or run `noctalia msg panel-toggle rozukke/jira:main`) to open the panel.
- Right-click the bar widget to force a refresh.
- Switch between **Board** (Kanban with drag-and-drop transitions, sprint picker, and quick ticket creation) and **List** views, filter by project or search text, and open any ticket to edit its description, add comments, transition status, copy its link, or open it in the browser.

## Requirements

- `jira` ([`jira-cli`](https://github.com/ankitpokhrel/jira-cli)) installed on `PATH` (or configured via `jira_bin`) and initialized with `jira init`.

## Settings

Configure under **Settings → Plugins → Jira** or `[plugin_settings."rozukke/jira"]` in `config.toml`:

| Key | Type | Default | Description |
| --- | --- | --- | --- |
| `jira_bin` | `string` | `"jira"` | Command name or absolute path to `jira-cli`. |
| `jira_config` | `string` | `""` | Optional base `jira-cli` config file path (defaults to `$JIRA_CONFIG_FILE` or `~/.config/.jira/.config.yml`). |
| `board_id` | `string` | `""` | Optional Jira board ID override (writes a cached config copy under the plugin data dir without modifying your base config). |
| `show_board_switcher` | `bool` | `false` | Show a board switcher dropdown in Board view populated via `jira board list`. |
| `jql` | `string` | `"project IS NOT EMPTY AND assignee = currentUser()"` | Base JQL query used to fetch assigned tickets. |
| `board_columns` | `string_list` | `["To Do", "In Progress", "In Review", "Done"]` | Ordered status names shown as columns in Board view. Extra statuses are appended automatically. |
| `done_columns` | `string_list` | `["Done", "Closed", "Resolved", "Cancelled"]` | Status names treated as done-type and stacked vertically in the rightmost Kanban lane. |
| `default_view` | `select` | `"board"` | Initial view when opening the panel (`"board"` or `"list"`). |
| `default_issue_type` | `string` | `"Task"` | Issue type used when quick-creating a ticket from the board. |
| `create_custom_fields` | `string_map` | `{}` | Extra `--custom key=value` pairs passed to `jira issue create`. |
| `teams` | `string_map` | `{}` | Map of Team display name to Jira Team UUID (from `.../jira/people/team/<uuid>`). Populates the Create Ticket and Detail Team dropdowns and auto-selects when the team name matches the sprint name. |
| `team_custom_key` | `string` | `"team"` | Custom field name passed via `--custom <key>=<team-id>` to `jira issue create` / `edit`. |
| `card_show_priority` | `bool` | `true` | Show priority badge on Kanban cards. |
| `card_show_release` | `bool` | `true` | Show fix version / release badge on Kanban cards. |
| `card_show_type` | `bool` | `false` | Show issue type badge on Kanban cards. |
| `card_show_team` | `bool` | `false` | Show Jira team badge on Kanban cards. |
| `card_show_labels` | `bool` | `false` | Show labels on Kanban cards. |
| `card_show_updated` | `bool` | `false` | Show last updated time on Kanban cards. |
| `max_results` | `int` | `50` | Maximum tickets fetched per refresh (5–100). |
| `refresh_interval` | `int` | `120` | Background refresh interval in seconds (15–3600). |

## IPC

Trigger an immediate background refresh:

```sh
noctalia msg plugin rozukke/jira:sync all refresh
```
