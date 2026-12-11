#!/usr/bin/env bash
# Wire Open Code Review (alibaba/open-code-review) into a GitHub repo: AI review comments on every PR.
# Asks for one thing, the LLM API key (hidden prompt, or an env var), then:
#   checks the key and model, sets repo secrets/vars, writes .github/workflows/ocr-review.yml on a branch,
#   opens a PR, and (with --runner self-hosted) installs a runner on this machine.
# The key goes only to GitHub secrets; it is never written to disk or passed on a command line.
#
# Usage: bash setup.sh [--repo owner/name] [--dir path] [--runner hosted|self-hosted]
#                      [--url URL] [--model MODEL] [--key-env VAR] [--dry-run]
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # setup.sh and ocr-review.yml live side by side
TOKEN_PLAN_URL="https://token-plan.maas.qwencloudapi.com/compatible-mode/v1"   # Qwen Cloud Token Plan (sk-sp-... keys)
PAYG_URL="https://dashscope-intl.aliyuncs.com/compatible-mode/v1"              # Qwen Cloud pay-as-you-go (sk-... keys)
URL="" MODEL=""   # picked from the key unless --url / --model are given
RUNNER="hosted" REPO="" DIR="$PWD" KEY_ENV="" DRY=0

while [ $# -gt 0 ]; do
  case "$1" in
    --repo) REPO="$2"; shift 2 ;;
    --dir) DIR="$2"; shift 2 ;;
    --runner) RUNNER="$2"; shift 2 ;;
    --url) URL="${2%/}"; shift 2 ;;
    --model) MODEL="$2"; shift 2 ;;
    --key-env) KEY_ENV="$2"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done
case "$RUNNER" in hosted|self-hosted) ;; *) echo "--runner must be hosted or self-hosted" >&2; exit 2 ;; esac

say() { printf '\n== %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
do_() { if [ "$DRY" = 1 ]; then echo "[dry-run] $*"; else "$@"; fi; }

# --- prerequisites ----------------------------------------------------------------------------
for c in gh git curl python3; do command -v "$c" >/dev/null || die "$c is not installed"; done
gh auth status >/dev/null 2>&1 || die "gh is not signed in: run 'gh auth login'"
cd "$DIR"; git rev-parse --show-toplevel >/dev/null 2>&1 || die "$DIR is not a git checkout (use --dir)"
cd "$(git rev-parse --show-toplevel)"
[ -n "$REPO" ] || REPO=$(gh repo view --json nameWithOwner --jq .nameWithOwner) || die "can't tell the GitHub repo (use --repo)"
DEFAULT=$(gh repo view "$REPO" --json defaultBranchRef --jq .defaultBranchRef.name)
[ "$(gh api "repos/$REPO" --jq .permissions.admin)" = true ] || die "you need admin on $REPO to set secrets"
NAME="${REPO#*/}"
say "Repo $REPO (default branch $DEFAULT), runner: $RUNNER"

# --- the one input: the key -------------------------------------------------------------------
KEY=""
if [ -n "$KEY_ENV" ]; then KEY="${!KEY_ENV:-}"; [ -n "$KEY" ] || die "\$$KEY_ENV is empty"
elif [ -n "${OCR_LLM_KEY:-}" ]; then KEY="$OCR_LLM_KEY"
elif [ -t 0 ]; then read -rsp "LLM API key (input hidden): " KEY; echo
else die "no key: run this in a terminal to be prompted, or pass --key-env VAR / set OCR_LLM_KEY"; fi
[ -n "$KEY" ] || die "empty key"

# Qwen Cloud: a Token Plan key (sk-sp-) and a pay-as-you-go key (sk- / sk-ws-) each work only on their own endpoint.
if [ -z "$URL" ]; then case "$KEY" in sk-sp-*) URL="$TOKEN_PLAN_URL" ;; *) URL="$PAYG_URL" ;; esac; fi
if [ -z "$MODEL" ]; then case "$URL" in "$PAYG_URL") MODEL="qwen3.8-flash" ;; *) MODEL="deepseek-v4.1-flash" ;; esac; fi

# --- check the key and model before touching the repo -----------------------------------------
say "Checking the key and model $MODEL against $URL"
auth() { printf 'Authorization: Bearer %s' "$KEY"; }
MODELS=$(auth | curl -sS -m 30 -H @- "$URL/models" || true)
python3 -c '
import sys, json
model = sys.argv[1]
try: d = json.loads(sys.stdin.read())
except Exception: sys.exit("the endpoint did not answer /models with JSON: wrong --url?")
if "data" not in d: sys.exit("key rejected: %s (Qwen Cloud Coding Plan keys only work inside coding tools, not CI; other providers need --url)" % str(d)[:200])
ids = [m["id"] for m in d["data"]]
if model not in ids: sys.exit("model %s not offered here. Available: %s" % (model, ", ".join(ids)))
' "$MODEL" <<<"$MODELS" || exit 1
# The action sends {"thinking":{"type":"disabled"}} by default; make sure the provider accepts it.
CHAT=$(auth | curl -sS -m 60 -H @- -H 'Content-Type: application/json' "$URL/chat/completions" \
  -d "{\"model\":\"$MODEL\",\"messages\":[{\"role\":\"user\",\"content\":\"say ok\"}],\"max_tokens\":10,\"thinking\":{\"type\":\"disabled\"}}" || true)
python3 -c 'import sys,json; d=json.loads(sys.stdin.read()); d["choices"][0]' <<<"$CHAT" 2>/dev/null \
  || die "a test chat call failed: ${CHAT:0:300}"
echo "key and model OK"

# --- secrets and variables (key via stdin only) -------------------------------------------------
say "Setting repo secrets and variables"
if [ "$DRY" = 1 ]; then echo "[dry-run] gh secret set OCR_LLM_AUTH_TOKEN / OCR_LLM_URL; gh variable set OCR_LLM_MODEL=$MODEL OCR_LLM_USE_ANTHROPIC=false"
else
  printf %s "$KEY" | gh secret set OCR_LLM_AUTH_TOKEN -R "$REPO"
  printf %s "$URL" | gh secret set OCR_LLM_URL -R "$REPO"
  gh variable set OCR_LLM_MODEL -R "$REPO" --body "$MODEL"
  gh variable set OCR_LLM_USE_ANTHROPIC -R "$REPO" --body false
fi
unset KEY

# --- self-hosted runner (optional) ----------------------------------------------------------------
RUNS_ON="ubuntu-latest"
if [ "$RUNNER" = self-hosted ]; then
  RUNS_ON="[self-hosted, $NAME]"
  ONLINE=$(gh api "repos/$REPO/actions/runners" --jq "[.runners[] | select(any(.labels[]; .name == \"$NAME\"))] | length")
  RDIR="$HOME/actions-runner/$NAME"
  if [ "$ONLINE" != 0 ]; then say "A runner with label '$NAME' is already registered; keeping it"
  else
    say "Installing a runner in $RDIR"
    case "$(uname -s)" in Darwin) OS=osx ;; Linux) OS=linux ;; *) die "self-hosted setup supports macOS and Linux only" ;; esac
    case "$(uname -m)" in arm64|aarch64) ARCH=arm64 ;; x86_64) ARCH=x64 ;; *) die "unsupported CPU $(uname -m)" ;; esac
    TAG=$(gh api repos/actions/runner/releases/latest --jq .tag_name); V="${TAG#v}"
    F="actions-runner-$OS-$ARCH-$V.tar.gz"
    WANT=$(gh api "repos/actions/runner/releases/tags/$TAG" --jq .body | grep -o "$OS-$ARCH-$V.tar.gz -->[0-9a-f]*" | sed 's/.*-->//')
    [ -n "$WANT" ] || die "no published checksum for $F"
    if [ "$DRY" = 1 ]; then echo "[dry-run] download $F (sha256 $WANT), config.sh --labels $NAME, svc.sh install+start"
    else
      [ ! -e "$RDIR/.runner" ] || die "$RDIR already holds a configured runner that GitHub doesn't list; remove it or fix it first"
      mkdir -p "$RDIR/_home" && cd "$RDIR"
      curl -fsSL -o "$F" "https://github.com/actions/runner/releases/download/$TAG/$F"
      [ "$(shasum -a 256 "$F" | cut -d' ' -f1)" = "$WANT" ] || die "checksum mismatch for $F"
      tar xzf "$F" && rm "$F"
      T=$(gh api -X POST "repos/$REPO/actions/runners/registration-token" --jq .token)
      ./config.sh --unattended --url "https://github.com/$REPO" --token "$T" \
        --name "$NAME-$(hostname -s)" --labels "$NAME" --work _work --replace >/dev/null
      # Jobs get their own HOME: the action writes ~/.opencodereview/config.json, which would
      # otherwise overwrite this user's own OCR config.
      echo "HOME=$RDIR/_home" >> .env
      if [ "$OS" = osx ]; then ./svc.sh install >/dev/null && ./svc.sh start >/dev/null
      else sudo ./svc.sh install "$USER" >/dev/null && sudo ./svc.sh start >/dev/null; fi
      cd - >/dev/null
      sleep 5
      gh api "repos/$REPO/actions/runners" --jq ".runners[] | select(.name == \"$NAME-$(hostname -s)\") | \"runner \(.name): \(.status)\""
    fi
  fi
fi

# --- workflow on a branch, then a PR ------------------------------------------------------------
say "Writing .github/workflows/ocr-review.yml"
WF=".github/workflows/ocr-review.yml"
NEW=$(sed "s/__RUNS_ON__/$RUNS_ON/" "$HERE/ocr-review.yml")
git fetch -q origin "$DEFAULT"
if [ "$(git show "origin/$DEFAULT:$WF" 2>/dev/null || true)" = "$NEW" ]; then
  say "Done: $DEFAULT already has this exact workflow"; exit 0
fi
[ -z "$(git status --porcelain)" ] || die "the working tree has uncommitted changes; commit or stash them first"
BRANCH="ci/ocr-review"
if [ "$DRY" = 1 ]; then echo "[dry-run] branch $BRANCH from origin/$DEFAULT, write $WF (runs-on: $RUNS_ON), commit, push, open PR"; exit 0; fi
git switch -q -C "$BRANCH" "origin/$DEFAULT"
mkdir -p .github/workflows && printf '%s\n' "$NEW" > "$WF"
git add "$WF" && git commit -q -m "Review PRs with Open Code Review ($MODEL)"
git push -q -f -u origin "$BRANCH"
PR=$(gh pr list -R "$REPO" --head "$BRANCH" --json url --jq '.[0].url')
[ -n "$PR" ] || PR=$(gh pr create -R "$REPO" --base "$DEFAULT" --head "$BRANCH" \
  --title "Review PRs with Open Code Review" \
  --body "Adds \`$WF\`: Open Code Review (alibaba/open-code-review v1.14.11, pinned) reviews each PR with \`$MODEL\` and posts inline comments plus one summary. Low effort, 1M-token cap per run, incremental re-reviews. Runs on \`$RUNS_ON\`. Re-run on any PR by commenting \`/open-code-review\`.")
say "PR: $PR"
echo "Next: merge it. Reviews only start once the workflow is on $DEFAULT (pull_request_target runs the default branch's copy)."
echo "Then test: comment /open-code-review on any open PR."
