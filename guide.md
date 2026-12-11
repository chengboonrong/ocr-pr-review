# AI code review on GitHub pull requests (Open Code Review)

This sets up [Open Code Review](https://github.com/alibaba/open-code-review) on a GitHub repo.
Once set up, every pull request gets review comments on the changed lines plus one summary comment.
Commenting `/open-code-review` on a PR runs the review again.

Setup is one script. The only thing it asks for is your LLM API key.

## What you need

- A clean local checkout of the GitHub repo, and admin rights on it.
- [`gh`](https://cli.github.com), signed in (`gh auth login`), plus `git`, `curl` and `python3`.
- An API key for an OpenAI-compatible LLM provider. The script is set up for [Qwen Cloud](https://qwencloud.com);
  see [Which Qwen Cloud key](#which-qwen-cloud-key) below.

## Which Qwen Cloud key

Qwen Cloud sells model access in two ways that suit this setup. Each key only works on its own endpoint.
The script reads the key's prefix and picks the endpoint and model for you.

| | Token Plan (subscription) | Pay-as-you-go |
|---|---|---|
| Key starts with | `sk-sp-` | `sk-` or `sk-ws-` |
| Cost | flat monthly fee for a pool of Credits. Individual plans run from about $6–8 a month (Lite, 2,500 Credits per 7 days) up to Pro | billed per token for what you use |
| When the quota runs out | reviews fail until the quota resets or you add a Credit Pack | reviews keep running and you keep paying |
| Model the script uses | `deepseek-v4.1-flash` | `qwen3.8-flash` |
| Get it | console → Token Plan, [usage](https://home.qwencloud.com/analytics/token-plan/individual) | console → API keys, [billing](https://home.qwencloud.com/billing/pay-as-you-go) |
| Good for | a known monthly bill, with a cap you can't go past | occasional reviews, or CI use you'd rather not run on a plan |

Before you pick:
- One review can use a lot of tokens. A 174-line change used about 680k tokens even at low effort.
  Watch your usage for the first few PRs before you choose a Token Plan tier.
- Qwen Cloud describes Token Plan as being for interactive use in AI coding and agent tools.
  Check the plan's terms allow automated CI reviews. If you're unsure, use pay-as-you-go.
- A **Coding Plan** key also starts with `sk-sp-`, but it only works inside coding tools such as
  Claude Code or Cursor. It won't work here.
- To use another model, pass `--model`. If your plan doesn't offer it, the script lists the models it does offer.

### Example: Token Plan key

From your repo checkout, load the key into a variable without it showing on screen or landing in your
shell history, then run the script:

```bash
read -rsp "Qwen Cloud key: " QWEN_KEY && export QWEN_KEY && echo
bash path/to/setup.sh --key-env QWEN_KEY --dry-run   # check the plan first
bash path/to/setup.sh --key-env QWEN_KEY             # then do it
unset QWEN_KEY
```

The key starts with `sk-sp-`, so the script uses the Token Plan endpoint and model. You should see:

```text
== Checking the key and model deepseek-v4.1-flash against https://token-plan.maas.qwencloudapi.com/compatible-mode/v1
key and model OK
```

To use another model from your plan, add `--model`, for example `--model qwen3.8-flash`.
If you see "key rejected" instead, check it's a Token Plan key and not a Coding Plan key. Both start with `sk-sp-`.

### Example: pay-as-you-go key

From your repo checkout, load the key into a variable without it showing on screen or landing in your
shell history, then run the script:

```bash
read -rsp "Qwen Cloud key: " QWEN_KEY && export QWEN_KEY && echo
bash path/to/setup.sh --key-env QWEN_KEY --dry-run   # check the plan first
bash path/to/setup.sh --key-env QWEN_KEY             # then do it
unset QWEN_KEY
```

The key starts with `sk-` or `sk-ws-`, so the script uses the pay-as-you-go endpoint and model. You should see:

```text
== Checking the key and model qwen3.8-flash against https://dashscope-intl.aliyuncs.com/compatible-mode/v1
key and model OK
```

To use a stronger or different model, add `--model`, for example `--model qwen3.8-max`.
If you'd rather not use a variable, run `bash path/to/setup.sh` alone and paste the key at the hidden prompt.

## Set it up

1. Get the two files next to this guide, `setup.sh` and `ocr-review.yml`, and keep them in the same folder.
2. Decide where reviews run:
   - **Public repo:** GitHub's own runners (the default). They're free for public repos.
   - **Private repo:** GitHub's runners use your account's paid Actions minutes. If you'd rather not
     use them, run reviews on your own Mac or Linux machine with `--runner self-hosted`. That machine
     has to be on for reviews to run.
3. From your repo checkout, run:

   ```bash
   bash path/to/setup.sh                          # GitHub's runners
   bash path/to/setup.sh --runner self-hosted     # this machine
   ```

   It asks for your key with hidden input. If the key is already in an environment variable,
   pass `--key-env VAR_NAME` instead.

   The script then does the rest:
   1. Checks the key and model with your provider, before changing anything.
   2. Saves the key and endpoint as GitHub repo secrets. The key isn't written to disk or shown in commands.
   3. With `--runner self-hosted`, installs a GitHub Actions runner on this machine. It starts
      automatically, and its jobs use their own home folder so they can't overwrite your own OCR settings.
   4. Opens a PR that adds `.github/workflows/ocr-review.yml`.
4. Merge that PR. Reviews only start once the workflow is on your default branch.
5. Test it: comment `/open-code-review` on any open PR and watch the **Actions** tab.
   With no open PR, the next one you open gets reviewed.

Add `--dry-run` to any command to see the plan first. A dry run changes nothing on GitHub or your
machine, but it does send your key to the provider once to check it.

Running the script again is safe. It re-saves the secrets, keeps an existing runner, and skips
the PR if your default branch already has the same workflow.

If an AI assistant runs this for you, give it the environment variable's name (`--key-env`).
Don't paste the key into the chat.

## Options

| Option | Default | What it does |
|--------|---------|--------------|
| `--runner hosted\|self-hosted` | `hosted` | where reviews run (see step 2) |
| `--url URL` | picked from the key: Token Plan or pay-as-you-go endpoint | any OpenAI-compatible base URL, for another provider or region |
| `--model NAME` | `deepseek-v4.1-flash` (Token Plan) or `qwen3.8-flash` (pay-as-you-go) | must be offered by the provider; if it isn't, the script lists the ones that are |
| `--key-env VAR` | hidden prompt | read the key from this environment variable |
| `--repo owner/name`, `--dir path` | the current checkout | set up a different repo or folder |
| `--dry-run` | off | show the plan without changing anything |

## What the workflow is set to, and why

| Setting | Value | Why |
|---------|-------|-----|
| Version | action pinned to v1.14.11 by commit, CLI pinned to `1.14.11` | the action installs the CLI on every run, so both are pinned to keep reviews repeatable |
| Effort | `low` | a 174-line change still used about 680k tokens at low effort |
| Token cap | 1,000,000 per run | one push can't use up your quota. Files left over when the cap is hit are listed in the summary |
| Incremental | on | re-reviews don't post a comment where the bot already commented |
| Trigger | PR opened or updated, or a `/open-code-review` comment from a repo member | works for PRs from forks too. The review only reads the diff; it never runs the PR's code |

## Troubleshooting

| What you see | Why | Fix |
|--------------|-----|-----|
| The job fails within seconds: "recent account payments have failed or your spending limit needs to be increased" | private repo, and GitHub's runners are blocked on billing | fix billing in GitHub and re-run the job, or run the script again with `--runner self-hosted` and merge the PR it opens |
| Nothing runs on PRs | the setup PR isn't merged yet | merge it |
| Nothing runs in a public repo | since 2 December 2026, GitHub blocks this trigger (`pull_request_target`) by default in public repos | Settings → Actions → Policies: allow `pull_request_target` and `issue_comment` for `ocr-review.yml` |
| "key rejected" | wrong key, a Coding Plan key, or a `--url` that doesn't match the key type | check the key. With a Qwen Cloud key, leave out `--url` so the script picks the endpoint |
| Reviews start failing partway through the month | the Token Plan quota is used up | wait for it to reset, add a Credit Pack, or move to a pay-as-you-go key by running the script again |
| Your local `ocr` settings got replaced by CI values | a self-hosted runner set up some other way shares your home folder | add `HOME=<runner folder>/_home` to the runner's `.env` file and restart the runner |
| Jobs wait forever on a self-hosted runner | the machine is off or asleep | wake it; queued jobs then start |

## Other platforms

This covers GitHub only. Open Code Review also has ready-made setups for GitLab CI, Gerrit,
Bitbucket, GitFlic and Codeup in the `examples/` folder of its repo.

The workflow is based on Open Code Review's example `examples/github_actions/ocr-review.yml`
(Apache-2.0).
