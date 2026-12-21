# noctalia-jira

A [Noctalia](https://noctalia.dev) plugin source shipping `rozukke/jira`: a bar widget, background sync service, and floating Kanban/list panel for managing assigned Jira tickets via [`jira-cli`](https://github.com/ankitpokhrel/jira-cli).

See [`jira/README.md`](jira/README.md) for plugin usage, requirements, and settings.

## Install

### Via Noctalia CLI

```sh
noctalia msg plugins source add noctalia-jira git https://github.com/rozukke/noctalia-jira
noctalia msg plugins enable rozukke/jira
```

### Via `config.toml`

```toml
[plugins]
enabled = ["rozukke/jira"]

[[plugins.source]]
name     = "noctalia-jira"
kind     = "git"
location = "https://github.com/rozukke/noctalia-jira"
enabled  = true

[widget.jira]
type = "rozukke/jira:counter"
```

Note: defining `[[plugins.source]]` in `config.toml` replaces Noctalia's default `official` and `community` sources; include them explicitly if you also use plugins from those repos.

## Local Development

Add a local checkout as a `path` source (`.luau` changes hot-reload; manifest edits apply on config reload):

```sh
noctalia msg plugins source add noctalia-jira-dev path ~/code/noctalia-jira
noctalia msg plugins enable rozukke/jira
```

Lint the plugin manifest and settings references:

```sh
noctalia plugins lint .
```

Optional editor type definitions for `luau-lsp`:

```sh
curl -O https://raw.githubusercontent.com/noctalia-dev/official-plugins/main/noctalia.d.luau
```

## AI disclaimer

The only thing I want to do less than writing Jira tickets is spending many hours optimising the act
of writing Jira tickets, and hence, I did not. Thank you Chappy!

<a href="https://0rwx.com">
  <picture>
    <source srcset="./assets/AI-X-dark.svg" media="(prefers-color-scheme: dark)">
    <img src="./assets/AI-X-light.svg" alt="AI:X" height="48">
  </picture>
</a>

