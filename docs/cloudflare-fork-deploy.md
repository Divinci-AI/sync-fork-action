# Auto-deploy a customer's Cloudflare Worker from a fork

This guide wires up the following flow:

```
  Divinci pushes to the upstream repo
        │
        ▼  (push)  notify-forks.yml triggers the fork's workflow
  Customer fork's "Sync from upstream" workflow runs
        │
        ▼  sync-fork-action mirrors the fork to upstream and pushes
  New commits land on the fork
        │
        ▼  (Cloudflare Workers Builds webhook)
  Cloudflare auto-deploys the Worker — no manual step
```

You control the **upstream** repo. The customer forks it, connects their fork
to Cloudflare Workers Builds, and from then on every push you make redeploys
their Worker automatically.

> **Terminology:** in this action, "upstream" is the source of truth (your
> repo) and "target" is the fork. The fork pulls *from* upstream.

---

## What goes where

| File | Repo | Purpose |
|------|------|---------|
| [`notify-forks.yml`](../examples/origin-repo/.github/workflows/notify-forks.yml) | **Upstream** (yours) | On push, triggers each fork's sync. |
| [`sync-from-upstream.yml`](../examples/customer-fork/.github/workflows/sync-from-upstream.yml) | **Fork** (customer's) | Mirrors the fork to upstream, then pushes. |

The fork workflow is itself mirrored from upstream, so keep a copy of
`sync-from-upstream.yml` in your upstream repo too. Both files carry an
`if: github.repository …` guard so the mirrored copies don't cross-fire.

---

## Tokens (least privilege)

Because GitHub treats the two repos as independent, a couple of scoped tokens
cross the boundary. Keep them as small as possible:

| Token | Who issues it | Stored in | Permission | Why |
|-------|---------------|-----------|------------|-----|
| `FORK_DISPATCH_TOKEN` | **Customer** | Upstream repo secrets | **Actions: write** on the fork only | Lets your push trigger the fork's workflow. Cannot read or modify the customer's code. |
| `UPSTREAM_READ_TOKEN` | **Divinci** | Fork repo secrets | **Contents: read** on the upstream only | Lets the fork fetch your code. **Only needed if your upstream repo is private.** |

We trigger the fork with `workflow_dispatch` (Actions: write) rather than
`repository_dispatch` (which would require the broader Contents: write) on
purpose — the dispatch token can start a workflow but can touch nothing else.

> **Creating these tokens:** see **[github-pat-setup.md](github-pat-setup.md)**
> for the exact fine-grained PAT steps and per-token permission selections.

### The `.github/workflows/` push caveat

A workflow's default `GITHUB_TOKEN` **cannot push changes to files under
`.github/workflows/`**. Because `reset` mode mirrors *everything*, ordinary
Worker-code pushes are fine, but the day you change a workflow file in the
upstream, the fork's sync push will be rejected. When that day comes, issue a
fork-scoped fine-grained PAT with **Contents: write + Workflows**, store it as
`FORK_PUSH_TOKEN` in the fork, and uncomment the `github_token:` line in
`sync-from-upstream.yml`.

---

## Setup steps

### 1. Upstream repo (yours)

1. Add `.github/workflows/notify-forks.yml` and
   `.github/workflows/sync-from-upstream.yml` (the latter just rides along to
   the fork).
2. Replace `UPSTREAM_OWNER/UPSTREAM_REPO` with this repo's `owner/repo` in both
   files, and set the matrix `fork:` entry to the customer's fork.
3. Ask the customer for a `FORK_DISPATCH_TOKEN` (fine-grained PAT, **Actions:
   write**, their fork only) and save it under
   *Settings → Secrets and variables → Actions*.

### 2. Customer fork

1. Fork your repo.
2. *Settings → Actions* → enable workflows (forks start with Actions disabled).
3. If your upstream is private, the customer saves your Divinci-issued
   `UPSTREAM_READ_TOKEN` (**Contents: read**) as a repo secret. If public, delete
   that line from the workflow.
4. Connect the fork to **Cloudflare Workers Builds** (Cloudflare dashboard →
   Workers → the Worker → Builds → connect GitHub repo → the fork, branch
   `main`). Cloudflare's webhook deploys on every push to `main`.

### 3. Verify

- Push a trivial change to upstream `main`.
- *Actions* tab on upstream → `Notify forks` runs.
- *Actions* tab on the fork → `Sync from upstream` runs, reports the synced
  commit(s), and pushes.
- Cloudflare → the Worker shows a new build/deploy.

---

## Why not just point Cloudflare at your repo directly?

You could, but the fork model keeps the deploy under the **customer's** GitHub
and Cloudflare accounts: their webhook, their build minutes, their control and
audit trail. The fork is the boundary the customer owns; the sync keeps it
current.

## Why instant dispatch instead of polling?

A scheduled poll (`schedule:` cron, 5-min minimum) needs **no cross-org tokens
at all** and is simpler to operate across many customers, at the cost of up to
a few minutes of latency. The `schedule:` block in `sync-from-upstream.yml` is
commented out as a ready safety-net. If per-fork token management ever becomes
a burden, switching to poll-only is a two-line change.
