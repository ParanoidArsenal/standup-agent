First, collect git data by running: `bash scripts/collect-standup-data.sh 2>/dev/null`

Use the output as "Pre-collected data" for the steps below.

# Ежедневный стендап-отчёт

Собрать вчерашнюю работу из Jira и GitLab, объединить с предварительно собранными git-данными (см. секцию "Pre-collected data") и сформировать стендап-отчёт на русском языке.

**ВАЖНО**: Git-данные, диапазон дат и JQL уже собраны. Не вызывай Bash для сбора git/даты/конфига — используй готовые данные.

---

## Step 1-3: Pre-collected (from script output)

Данные уже собраны:
- `date_range` — диапазон дат
- `since_date` — начальная дата для JQL/API
- `jql` / `jql_updated` — JQL для тикетов с активностью со вчера (для «Сделано вчера», «Заблокировано»)
- `jql_sprint` — JQL для открытых задач текущего спринта (для «Планы на сегодня»)
- `is_monday` — флаг понедельника (для заголовка "Сделано (пт-вс)")
- Git commits — список коммитов по репозиториям с diffstat и файлами

Извлеки эти значения из вывода скрипта и используй их напрямую.

## Step 4: Collect Jira + GitLab (parallel)

**Make these 4 tool calls in a SINGLE turn (parallel)** to save round-trips:

1. `mcp__jira__jira_search` with the pre-computed `jql_updated` — тикеты с активностью со вчера. Pass only `{ "jql": "<jql_updated>" }` — do **not** pass a `fields` parameter (the default response already includes summary, status, type, priority, and assignee). If you do pass `fields`, it must be a JSON array of strings, never a comma-separated string, or Jira will return 400.
2. `mcp__jira__jira_search` with the pre-computed `jql_sprint` — открытые задачи текущего спринта для раздела «Планы на сегодня». Same call shape as above.
3. `mcp__gitlab__list_my_merge_requests` with `{ "state": "merged", "per_page": 20 }`.
4. `mcp__gitlab__list_my_merge_requests` with `{ "state": "opened", "per_page": 10 }`.

For each issue returned, extract:
- Issue key (e.g., PROJ-1234)
- Summary
- Status name (Done, In Progress, Blocked, In Review, etc.)
- Priority (from `jql_sprint` response — needed for ordering today's plans)

Maintain two separate Jira pools:
- **`jira_updated`** — результаты `jql_updated` (вчерашняя активность)
- **`jira_sprint`** — результаты `jql_sprint` (открытые задачи спринта)

Group `jira_updated` issues by status name:
- **Done**: status is "Done", "Closed", "Resolved", "Released"
- **In Progress**: status is "In Progress", "In Review", "In Development", "Code Review"
- **Blocked**: status is "Blocked", "On Hold", "Waiting", "Impediment"
- **Unknown statuses**: default to **In Progress** (Doing today) — do not drop them

### 4a. Enrich claimed tickets (optional, on-demand)

После Step 6a — для каждого `claimed_jira_key` (тикета, связанного с коммитом или MR) при необходимости вызови `mcp__jira__jira_get_issue` с `{ "issue_key": "TICKET-ID" }`, чтобы получить `description`. Используй это **только** тогда, когда Jira summary настолько непонятен, что коллеги не поймут, о чём речь (например, summary = «fix» или «update»). Возьми из описания 1 короткую **нетехническую** фразу о сути задачи (что исправлено / что добавлено с точки зрения пользователя). Не вызывай для каждого тикета — только там, где реально нужно. **Никогда** не добавляй названия файлов, компонентов, хуков, функций или деталей реализации.

If Jira MCP is unavailable or the `jira_search` tool call fails, add "(Jira недоступна)" note in the output and continue with other sources. Если недоступен только один из двух `jira_search` — используй то, что получилось, и пометь пропущенный блок соответственно.

## Step 5: Collect GitLab MR activity

Use `list_my_merge_requests` to collect MR data. If unavailable, add "(GitLab недоступен)" and continue.

**IMPORTANT**: The MR responses can be very large. Do NOT attempt to re-read or re-fetch truncated tool responses via Read, Bash, or any workaround. Work only with the data returned directly by the tool call. If truncated, use whatever MRs are visible.

### 5a. Fetch merged MRs

Call `list_my_merge_requests` with `{ "state": "merged", "per_page": 20 }`. Filter to MRs where `merged_at` is within the date range from Step 2.

For each MR extract: `iid`, `title`, `source_branch`, `references`, `web_url`, `merged_at`. Extract project name from `references` (part before `!`).

### 5b. Fetch open MRs (optional, skip if short on time)

Call `list_my_merge_requests` with `{ "state": "opened", "per_page": 10 }`.

Only process the first 10 MRs returned. For each: if `updated_at` is >2 days ago, mark as **stale** (Attention). Otherwise skip — open MRs are lower priority for the standup.

### 5c. Error handling

If either call fails or response is truncated, add "(GitLab недоступен)" and continue.

## Step 6: Cross-reference and deduplicate

Merge the three data sources into deduplicated standup lines. Use three tracking sets — `claimed_commits`, `claimed_jira_keys`, `claimed_mr_ids` — all initially empty. An item added to a tracking set must not appear as a separate entry again.

This is a two-pass process. Pass 1 (steps 6a) builds associations. Pass 2 (step 6b) assigns sections and emits lines. This avoids forward-reference issues between steps.

### 6a. Pass 1 — Build associations

Scan all data to build a map of related items. For each association found, record it but do not assign sections yet.

**Commit → Jira**: For each commit, scan its message for Jira issue keys using the regex `[A-Z]+-\d+`. Take the **first** key found. If that key matches a Jira issue collected in Step 4, associate the commit with that Jira ticket. Add the commit to `claimed_commits` and the Jira key to `claimed_jira_keys`. If multiple commits match the same Jira key, they all associate with the same ticket (one output line).

**Commit → MR**: For each commit (claimed or unclaimed), compare its `repo_name` to the project name extracted from each MR's `references.full` (the last path component before `!`). If a match is found, associate the commit with that MR and add the MR to `claimed_mr_ids`.

**MR → Jira via source_branch**: For each unclaimed MR (not in `claimed_mr_ids`), scan its `source_branch` for Jira issue keys using the regex `[A-Z]+-\d+`. If a key matches an unclaimed Jira issue from Step 4, associate them. Add the Jira key to `claimed_jira_keys` and the MR to `claimed_mr_ids`.

### 6b. Pass 2 — Assign sections and build output lines

Using the associations from 6a, build the final output lines. For each group of associated items, determine the section and format.

**Link rules (apply to all lines below)**:
- Render Jira ticket IDs as Markdown links: `[TICKET-ID](JIRA_BASE_URL/browse/TICKET-ID)`. Use the JIRA_BASE_URL from environment or standup.conf.
- Render MR references as Markdown links using the MR's `web_url`: `[MR !N](web_url)`.
- Keep the surrounding text (summary, project name, status) as plain text.

**Items with a Jira ticket association** (from commit→Jira or MR→Jira matches):
- **Section assignment — override rule**: if the Jira ticket has an associated merged MR (from any match path), assign to **Done** regardless of Jira status. Otherwise, use the Jira status (Done/Doing/Blocked per Step 4 rules). The merged MR is ground truth — if the Jira status is "In Progress" but a merged MR exists, promote to **Done**.
- **Format with both Jira and merged MR**: `[TICKET-ID](jira-url) Jira summary (repo_name) — [MR !N](mr-url) merged`
- **Format with Jira and open MR**: `[TICKET-ID](jira-url) Jira summary — [MR !N](mr-url) in review`
- **Format with Jira only** (no MR match): `[TICKET-ID](jira-url) Jira summary (repo_name)`
- Use the Jira summary (not the commit message) as the description
- **Enrichment (optional, only for vague summaries)**: when the Jira summary alone is too vague to understand the task (e.g. «fix», «update», «changes»), append a short `— <1-sentence gist>` pulled from the Jira description via `jira_get_issue` (Step 4a). Describe **what** was fixed or added from the user/business perspective, NOT how it was implemented. Do NOT mention file names, component names, function names, libraries, hooks, or any code-level details — the standup is shared with team members who need to understand what changed, not how.

**Unclaimed commits** (not in `claimed_commits`): group by `repo_name`. For each group, summarize in **non-technical, user-facing language** what was changed (e.g. «мелкие правки UI на странице цен» instead of listing file names or component internals):
- Emit one line per logical change: `repo_name: краткое описание`
- Merge trivially related commits into one line where possible
- Assign to **Done**

**Unclaimed Jira issues** (not in `claimed_jira_keys`): emit each with its status-based section:
- `[TICKET-ID](jira-url) Jira summary (status)` → section per Step 4 classification (Done/Doing/Blocked)

**Unclaimed MRs** (not in `claimed_mr_ids`): emit based on state (always link `MR !N` to `web_url`):
- Merged → **Done**: `[MR !N](web_url) merged — Title (project-name)`
- Open, not stale → **Doing**: `[MR !N](web_url) — waiting for review (project-name)`
- Open, stale → **Attention**: `[MR !N](web_url) — without review for N days (project-name)`

### 6c. Cross-section dedup check

After assembling all sections, verify: no Jira ticket key appears in more than one section. If a duplicate is found, keep the entry in the higher-priority section (Done > Doing > Blocked) and suppress it from the lower-priority section.

### 6d. Build «Планы на сегодня» from sprint pool

Раздел «Планы на сегодня» формируется отдельно и не совпадает с «Doing» из Step 4 — он строится из `jira_sprint` (всех открытых тикетов текущего спринта, назначенных на пользователя) и открытых MR, требующих действий.

Алгоритм:

1. **Continuation (высший приоритет)** — тикеты, которые пользователь уже трогал: есть в `jira_sprint` И в `claimed_jira_keys` И их yesterday-section НЕ Done (т. е. работа не закрыта):
   - Статус In Progress / In Review / Code Review → продолжаем в работе сегодня
   - Формат: `[TICKET-ID](jira-url) Jira summary (В работе, продолжение)`

2. **Open MRs requiring action** — открытые MR пользователя (из Step 5b) вне зависимости от stale:
   - Формат: `[MR !N](web_url) — ожидает ревью / доработка по замечаниям (project-name)`
   - Stale (>2 дней) остаётся в «Внимание», но упоминается и здесь как текущая работа

3. **Next up (новые тикеты)** — тикеты из `jira_sprint`, НЕ попавшие в Continuation, отсортированные по приоритету (Highest → Lowest), затем по `updated DESC`. Возьми **до 3–5 штук** — это пул того, что планируется взять в работу сегодня:
   - Статус To Do / Open / Backlog / Selected for Development → «в план»
   - Статус In Progress / Code Review, но без коммитов/MR вчера → «возобновить»
   - Формат: `[TICKET-ID](jira-url) Jira summary (Status, Priority)`

4. **Blocked tickets (из `jira_sprint`)** — если в спринте есть тикеты со статусом Blocked/On Hold, которые не попали в «Заблокировано» из `jira_updated` (например, заблокированы давно, без вчерашней активности), включи их в «Заблокировано», пометив причину блокера, если она известна (первая строка `description` из `jira_get_issue`).

5. **Dedup**: ни один тикет не должен попадать в «Планы на сегодня», если он уже в «Сделано вчера» со статусом Done (работа закрыта). Continuation-записи должны ссылаться на контекст вчерашней работы (упомяни репо/MR в скобках, если они есть).

Если `jira_sprint` пуст или Jira недоступна, пропусти шаги 1/3/4 и собери раздел только из open MRs (шаг 2); если MR тоже нет — вывод раздела `### Планы на сегодня` пропусти.

## Step 7: Format the standup

Use today's date formatted as DD.MM.YYYY.

```markdown
## Стендап — DD.MM.YYYY

### Сделано вчера
- [[TICKET-ID](jira-url)] Описание (repo) — [MR !N](mr-url) влит
- repo-name: Краткое нетехническое описание сделанной работы

### Планы на сегодня
- [[TICKET-ID](jira-url)] Jira summary (В работе, продолжение — repo / MR если есть)
- [[TICKET-ID](jira-url)] Jira summary (To Do, Priority — в план)
- [MR !N](mr-url) — ожидает ревью / доработка по замечаниям (project-name)

### Заблокировано
- [[TICKET-ID](jira-url)] Описание (Заблокировано — причина, если известна)

### Внимание
- [MR !N](mr-url) — без ревью N дней
```

Rules:
- If a section is empty, omit it entirely (не выводить пустые секции)
- If ALL sections are empty, output: "Вчера активности не было"
- Keep each line concise — one line per item
- Include ticket IDs and MR numbers where available
- For Monday standups, header says "Сделано (пт–вс)" instead of "Сделано вчера"
- All output text must be in Russian

## Step 8: Deliver the standup

### 8a. Always print to stdout

Output the full formatted standup (from Step 7) to the conversation. This happens unconditionally — even if Mattermost posting succeeds, the standup is always visible in the conversation.

### 8b. Post to Mattermost (if configured)

Check whether `STANDUP_CHANNEL_ID` was read from `standup.conf` and is **non-empty** (not blank, not missing).

**If `STANDUP_CHANNEL_ID` is empty or was not set**: skip Mattermost posting entirely. Output:
> Mattermost не настроен — стендап выведен только в консоль

**If `STANDUP_CHANNEL_ID` is non-empty**: attempt to post using the `mcp__mattermost__send_message` tool.

**If the `send_message` tool call fails**: do NOT fail the standup. Output:
> Не удалось отправить в Mattermost — стендап выведен только в консоль

## Error handling

- Repo doesn't exist → skip silently
- Git command fails → skip repo, continue
- Jira unavailable → add note "(Jira недоступна)", continue
- GitLab unavailable → add note "(GitLab недоступен)", continue
- Mattermost unavailable → print to stdout only
- No activity at all → output "Вчера активности не было"
