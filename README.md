# flowkeeper

Nightly backup of every n8n workflow to a GitHub repository, one clean JSON file per workflow.
Ships as an **importable n8n workflow** and as an equivalent **Bash script**.

## What and why

n8n stores workflows in its database. If the server dies, or someone breaks a workflow at 2 a.m.,
you want a readable, versioned copy somewhere else, without runtime data or secrets in it.

flowkeeper fetches all workflows through the n8n public API, removes what does not belong in
version control (`staticData`, `pinData`, credential references, volatile timestamps), sorts keys
for stable diffs, and commits one file per workflow to a git repository. Restoring is a plain
**Workflows → Import from file** in n8n; credentials are re-selected after import.

## Features

- Two interchangeable runners:
  - `flowkeeper.workflow.json`: n8n workflow (schedule + manual trigger), uses only core nodes and the GitHub REST API
  - `flowkeeper.sh`: Bash + `curl` + `jq` + `git`, for cron on any machine
- One file per workflow: `workflows/<slug>--<id>.json`
- Strips `staticData`, `pinData`, node `credentials`, `shared`, `versionId`, `createdAt`/`updatedAt`, `meta`
- Sorted keys, 2-space indentation: meaningful git diffs
- Change detection: unchanged files are skipped (git blob SHA-1 comparison in the n8n version, `git diff` in Bash), so no empty commits
- Workflows deleted in n8n are removed from the repo (optional), with a guard against wiping the folder on an empty API answer
- Cursor pagination (any number of workflows)

## Requirements

- n8n 1.x or 2.x with the public API enabled and an API key (Settings → n8n API)
- A GitHub repository (private recommended) and a fine-grained personal access token with
  **Contents: Read and write** on that repository only
- For the Bash version: `bash`, `curl`, `jq`, `git`, `iconv`, and push access (SSH deploy key or HTTPS token)

## Quick start

### Option A - n8n workflow

1. In n8n: **Workflows → Import from file** → `flowkeeper.workflow.json`.
2. Create two **Header Auth** credentials:
   - `n8n API`: name `X-N8N-API-KEY`, value = your n8n API key → select it on **Fetch workflows**
   - `GitHub`: name `Authorization`, value `Bearer <token>` → select it on **List repo folder** and **Commit file**
3. Edit the **Config** node: `n8nBaseUrl`, `githubOwner`, `githubRepo`, `githubBranch`, `folder`.
4. Click **Execute workflow** once to check, then **activate** it (runs every night at 02:00, instance timezone).

### Option B - Bash script

```bash
git clone https://github.com/APPE-CORE/flowkeeper.git /opt/flowkeeper
cd /opt/flowkeeper
cp .env.example .env && chmod 600 .env       # fill N8N_BASE_URL, N8N_API_KEY, REPO_DIR, GIT_REMOTE
./flowkeeper.sh --dry-run                    # list the files it would write
./flowkeeper.sh                              # fetch, commit, push
crontab -e                                   # see examples/crontab.example
```

## Configuration

**n8n workflow** - `Config` node:

| Field | Example | Purpose |
|---|---|---|
| `n8nBaseUrl` | `https://n8n.example.com` | Base URL of the instance to back up |
| `githubOwner` / `githubRepo` | `your-github-user` / `n8n-workflows-backup` | Target repository |
| `githubBranch` | `main` | Branch to commit to (must exist) |
| `folder` | `workflows` | Folder inside the repository |
| `keepActive` | `true` | Keep the `active` flag in the files |
| `deleteRemoved` | `true` | Delete files of workflows removed from n8n |

Schedule: edit the cron expression of the **Every night** trigger (`0 2 * * *`).

**Bash script** - environment or `.env` file:

| Variable | Default | Purpose |
|---|---|---|
| `N8N_BASE_URL` | - | Instance URL |
| `N8N_API_KEY` | - | n8n API key |
| `REPO_DIR` | - | Local clone of the backup repository |
| `GIT_REMOTE` | - | Used to clone `REPO_DIR` if missing, and to push |
| `GIT_BRANCH` | `main` | Branch |
| `BACKUP_FOLDER` | `workflows` | Folder inside the repository |
| `KEEP_ACTIVE` | `1` | Keep the `active` flag |

Options: `--env FILE`, `--dry-run`, `--no-push`.

## Restore

- One workflow: n8n → **Workflows → Import from file** → pick the JSON, then re-select credentials on the nodes that need them.
- All workflows (CLI, inside the n8n container): `n8n import:workflow --separate --input=/path/to/workflows`

Keep your n8n `N8N_ENCRYPTION_KEY` safe separately: flowkeeper never exports credentials.

## Project structure

```
flowkeeper.workflow.json   importable n8n workflow
flowkeeper.sh              Bash alternative
src/prepare-files.js       code of the "Prepare files" node (clean, diff, build GitHub requests)
scripts/build-workflow.py  regenerates flowkeeper.workflow.json from src/
.env.example               settings for the Bash version
examples/crontab.example   nightly cron line
```

## How the n8n workflow works

```
Every night / Run manually
  → Config
  → List repo folder      GET /repos/{owner}/{repo}/contents/{folder}   (existing files + blob SHAs)
  → Fetch workflows       GET {n8n}/api/v1/workflows (cursor pagination)
  → Prepare files         clean each workflow, compare blob SHA, emit PUT / DELETE requests
  → Anything to commit?
      → Commit file       PUT|DELETE /repos/{owner}/{repo}/contents/{path}  (one at a time)
      → No change
```

Each changed workflow becomes one commit through the GitHub Contents API; the Bash version makes one commit per run.

## License

MIT - Copyright (c) 2026 APPE-CORE. See [LICENSE](LICENSE).
