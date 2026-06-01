# Creating the GitHub tokens (with the right scopes)

This action moves commits between two repositories that GitHub treats as
independent, so one or two scoped tokens cross the boundary. This page is the
exact, click-by-click recipe for creating them as **fine-grained personal
access tokens** with the **least privilege** that works.

> **Use fine-grained tokens, not classic.** A classic PAT with the `repo` scope
> would work, but it grants read/write to *every* repo the creator can access.
> Fine-grained tokens are scoped to a single repository and a single
> permission, which is what you want here.

## Which token(s) you need

| Token | Needed when | Created by | Lives in | Single permission |
|-------|-------------|------------|----------|-------------------|
| **`FORK_DISPATCH_TOKEN`** | Always (instant-dispatch trigger) | **Customer** | The **upstream** repo's Actions secrets | **Actions: Read and write** on the fork |
| **`UPSTREAM_READ_TOKEN`** | Only if the upstream repo is **private** | **Divinci** | The **fork's** Actions secrets | **Contents: Read-only** on the upstream |
| **`FORK_PUSH_TOKEN`** | Only if the upstream changes files under `.github/workflows/` | **Customer** | The **fork's** Actions secrets | **Contents: Read and write** + **Workflows: Read and write** on the fork |

If you use the polling trigger instead of instant dispatch, you need **none**
of these for a *public* upstream — the fork's built-in `GITHUB_TOKEN` is enough.

---

## Step 1 — Generate a fine-grained PAT

The flow is identical for every token; only the **resource owner**,
**repository**, and **permission** differ (see Step 2).

1. Sign in as the account that should *own* the token (see the table — the
   customer for `FORK_DISPATCH_TOKEN`, Divinci for `UPSTREAM_READ_TOKEN`).
2. Go to **GitHub → your avatar → Settings → Developer settings → Personal
   access tokens → Fine-grained tokens**
   (direct link: <https://github.com/settings/personal-access-tokens/new>).
3. **Token name:** something obvious, e.g. `sync-fork-dispatch (customer X)`.
4. **Resource owner:** if the repo belongs to an organization, pick that org
   here (not your personal account). Org-owned tokens may need an org admin to
   approve them before they work.
5. **Expiration:** set a real expiry (e.g. 90 days) and calendar a renewal.
   Avoid "No expiration".
6. **Repository access → Only select repositories →** choose the **single**
   repository this token is for (the fork, or the upstream — see the table).
7. Set the permission from **Step 2**, then **Generate token** and **copy it
   now** (you can't see it again).

> **SAML/SSO orgs:** after creating the token, you may need to click
> **Configure SSO → Authorize** next to the token so it can access org repos.

---

## Step 2 — The exact permission per token

Fine-grained tokens default every permission to **No access**. Change only the
one listed below; leave everything else at No access.

### `FORK_DISPATCH_TOKEN` (customer → upstream)
- Repository access: **the customer's fork only**
- **Repository permissions → Actions → Read and write**

That is all it can do: start workflows. It **cannot read or modify code**. We
trigger the fork with `workflow_dispatch` precisely so this token stays this
small. (A `repository_dispatch` trigger would instead require the broader
*Contents: write* — which is why we don't use it.)

### `UPSTREAM_READ_TOKEN` (Divinci → fork) — private upstream only
- Repository access: **the upstream (Divinci) repo only**
- **Repository permissions → Contents → Read-only**

Lets the fork `git fetch` the private upstream. Read, one repo, nothing else.

### `FORK_PUSH_TOKEN` (customer → fork) — only if syncing workflow files
- Repository access: **the customer's fork only**
- **Repository permissions → Contents → Read and write**
- **Repository permissions → Workflows → Read and write**

Only needed because a workflow's built-in `GITHUB_TOKEN` is **not allowed to
push changes to `.github/workflows/`**. If the upstream never changes its
workflow files, you don't need this token.

---

## Step 3 — Store each token as a repository secret

Put each token in the repo named in the table (**not** the repo where it was
created, unless they're the same):

1. Open that repo → **Settings → Secrets and variables → Actions**.
2. **New repository secret**.
3. **Name** it exactly as in the table (`FORK_DISPATCH_TOKEN`, etc.).
4. Paste the token value → **Add secret**.

The workflows reference them as `${{ secrets.FORK_DISPATCH_TOKEN }}` and so on.

---

## Step 4 — Verify

Push a trivial commit to the upstream's default branch and watch:

- Upstream **Actions** tab → `Notify forks` succeeds. If it 404s or says
  "Resource not accessible", the `FORK_DISPATCH_TOKEN` is missing the
  **Actions: write** permission, points at the wrong repo, or (org) needs SSO
  authorization.
- Fork **Actions** tab → `Sync from upstream` runs and pushes.
- A `403`/`could not read Username` during the upstream fetch means the upstream
  is private and `UPSTREAM_READ_TOKEN` is missing or under-scoped.
- A push error mentioning `refusing to allow ... workflow` means a workflow file
  changed and you need `FORK_PUSH_TOKEN` (see Step 2).

---

## Rotating and revoking

- Tokens expire on the date you set — renew by generating a new one and updating
  the secret. Nothing else changes.
- To revoke immediately: the owning account → **Settings → Developer settings →
  Fine-grained tokens →** the token → **Delete**. The dependent sync simply
  stops working until replaced; nothing is damaged.
