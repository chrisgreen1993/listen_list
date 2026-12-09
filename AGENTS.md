# Agent guide

## Project

Listen List is an Elixir/Phoenix app for discovering music from r/indieheads. It uses PostgreSQL, Ecto, Phoenix LiveView, Tailwind, and Swoosh. See `README.md` for local setup and import instructions.

## Where to work

- `lib/listen_list/`: domain logic, Ecto schemas and contexts, Reddit import code, email, and scheduled jobs.
- `lib/listen_list_web/`: router, controllers, LiveViews, components, and HEEx templates.
- `lib/mix/tasks/`: manual Reddit import tasks.
- `priv/repo/migrations/`: database schema changes; add a migration instead of editing an existing one.
- `assets/`: CSS, JavaScript, and Tailwind configuration.
- `test/`: ExUnit tests; `test/support/` contains fixtures and database/connection case helpers.

## Local workflow

1. Set up Elixir and PostgreSQL (or use `devbox shell`); copy `.env.template` to `.env.dev` and source it as described in `README.md`. Do not commit local env files or credentials. `mix setup` sets `core.hooksPath` to `.githooks`, whose `post-checkout` hook copies the files in `.worktreeinclude` (currently `.env.dev`) into new worktrees; run `git worktree add` as usual and the worktree is ready to source.
2. Run `mix setup` to fetch dependencies, set up the database, and build assets. Run `mix phx.server` to start the app.
3. Run `mix test` for tests (this alias creates/migrates the test database). PostgreSQL must be available; the test config expects `postgres`/`postgres` on localhost. For a focused run, use `mix test path/to/test.exs`.
4. Before finishing changes, run `mix format --check-formatted`, `mix compile --warnings-as-errors`, and `mix test` where the environment permits. CI runs these checks in `.github/workflows/test.yml`.

## Conventions

- Follow existing contexts and schemas for data changes; keep web-facing behavior in `lib/listen_list_web/` and business logic in `lib/listen_list/`.
- Add or update ExUnit tests for behavioral changes. Database tests use `ListenList.DataCase` or `ListenListWeb.ConnCase` and Ecto SQL Sandbox; reuse fixtures in `test/support/fixtures/`.
- Format Elixir, HEEx, and migrations with `mix format` (`.formatter.exs` configures the LiveView HTML formatter).
- Avoid running import tasks or enabling scheduled jobs during routine tests: imports contact external services and may change local data. Scheduled jobs are conditional on `:enable_jobs` in `lib/listen_list/application.ex`.
- Keep secrets out of source control; `config/runtime.exs` reads Reddit and Mailgun credentials from environment variables.
