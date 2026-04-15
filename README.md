# standup-prep-agent

Ежедневный стендап для Claude Code: одна команда `/standup` собирает вчерашнюю работу из git, Jira и GitLab, строит планы на сегодня из открытого спринта и формирует готовый к публикации отчёт на русском. Опционально постит в Mattermost.

## Как это работает

Запускается через slash-команду `/standup` в Claude Code:

1. `scripts/collect-standup-data.sh` — парсит `standup.conf`, считает диапазон дат (вчера или пт-вс по понедельникам), собирает коммиты автора за период по каждому репо из списка с diffstat и списком файлов, печатает готовые JQL для Jira.
2. MCP-серверы `jira` и `gitlab` (из каталога `mcp-servers/`, запускаются через `scripts/run-mcp.sh`) параллельно подтягивают:
   - тикеты с активностью со вчера (для «Сделано вчера» / «Заблокировано»),
   - открытые тикеты текущего спринта (для «Планы на сегодня»),
   - влитые MR за диапазон,
   - свои открытые MR (для stale-алертов и «в ревью»).
3. Команда `/standup` (см. `.claude/commands/standup.md`) кросс-линкует коммиты ↔ Jira ↔ MR, дедуплицирует, строит четыре секции: Сделано вчера · Планы на сегодня · Заблокировано · Внимание.
4. Если `STANDUP_CHANNEL_ID` задан в `standup.conf` — MCP `mattermost` постит отчёт в канал.

## Установка в свой проект

```bash
scripts/install-to-project.sh /path/to/your/project
```

Скрипт кладёт в целевую директорию `.mcp.json`, `scripts/run-mcp.sh`, `scripts/collect-standup-data.sh`, `mcp-servers/*` (без `node_modules`), `.claude/commands/standup.md` и создаёт/сливает `.claude/settings.local.json` с включёнными серверами. Зависимости MCP-серверов подтянутся автоматически при первом запуске (`run-mcp.sh` делает `npm install` и `npm run build` если чего-то не хватает).

## Конфигурация

### `standup.conf`

Скопируй из шаблона и подставь свои значения:

```bash
cp standup.conf.example standup.conf
```

Поля:
- `AUTHOR_EMAIL` — email, которым подписаны твои git-коммиты (должен совпадать с `git config user.email` в целевых репо).
- `STANDUP_CHANNEL_ID` — Mattermost channel ID. Пусто → отчёт только в консоль.
- `REPOS=( ... )` — пути до репо, которые сканировать. `~` раскрывается автоматически, несуществующие пропускаются молча.

### `.env.mcp`

Токены для MCP-серверов. Скопируй шаблон:

```bash
cp .env.mcp.example .env.mcp
```

Содержит `JIRA_URL` + `JIRA_TOKEN` (+ опциональный `JIRA_JSESSIONID` для аттачей), `GITLAB_URL` + `GITLAB_TOKEN`, опционально `MATTERMOST_URL` + `MATTERMOST_TOKEN`, `CAILA_BASE_URL` + `CAILA_API_KEY`. Файл в `.gitignore` — в репо не попадёт.

## Использование

В любом проекте, куда установлены команда и MCP:

```
/standup
```

Опционально — с уточнением:

```
/standup - экспортируй отчёт в csv
```

Вывод — готовый markdown со ссылками на тикеты и MR. Если `STANDUP_CHANNEL_ID` настроен, параллельно отправится в Mattermost.

## Структура репо

```
.claude/commands/standup.md           # сам slash-command (логика сборки отчёта)
scripts/
  collect-standup-data.sh             # pre-collector: git diffstats + JQL
  run-mcp.sh                          # запуск MCP-сервера по имени
  install-to-project.sh               # установка в сторонний проект
mcp-servers/
  jira/                               # MCP-сервер Jira (search, get_issue, comments, ...)
  gitlab/                             # MCP-сервер GitLab (list_my_merge_requests, ...)
  mattermost/                         # MCP-сервер Mattermost (send_message)
  caila/                              # MCP-сервер CAILA (поиск сервисов, бонус)
.mcp.json                             # регистрация MCP-серверов для Claude Code
standup.conf.example                  # шаблон конфигурации
.env.mcp.example                      # шаблон токенов
```

## Безопасность

- `.env.mcp` и `.claude/settings.local.json` в `.gitignore` — не коммитятся.
- История репо просканирована на известные «отпечатки» токенов (`glpat-*`, Jira PAT, JSESSIONID, CAILA key) — чистая.
- Разрешения на MCP-инструменты (`mcp__jira__jira_search`, `mcp__gitlab__list_my_merge_requests`, и т.д.) заранее добавлены в локальный allow-list, чтобы `/standup` не спрашивал подтверждение на каждый вызов.

## Отладка

- Скрипт без Claude: `bash scripts/collect-standup-data.sh` — печатает всё, что увидит команда на вход.
- Проверить, что MCP-сервер поднимается: `bash scripts/run-mcp.sh jira` должен вывести `Jira MCP server running on stdio`.
- Если `/mcp` показывает «Failed to reconnect» — скорее всего не установлены зависимости в `mcp-servers/<name>/node_modules/`; `run-mcp.sh` сам починит при следующем запуске.
