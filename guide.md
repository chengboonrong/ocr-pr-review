# AI code review on GitHub pull requests (Open Code Review)

This sets up [Open Code Review](https://github.com/alibaba/open-code-review) on a GitHub repo.
Once set up, every pull request gets review comments on the changed lines plus one summary comment.
Commenting `/open-code-review` on a PR runs the review again.

Setup is one script. The only thing it asks for is your LLM API key.

## What you need

- A clean local checkout of the GitHub repo, and admin rights on it.
- [`gh`](https://cli.github.com), signed in (`gh auth login`), plus `git`, `curl` and `python3`.
- An API key for an OpenAI-compatible LLM provider. By default the script uses a
  [Qwen Cloud](https://qwencloud.com) Token Plan key (starts with `sk-sp-`) and the model
  `deepseek-v4.1-flash`.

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
| `--url URL` | Qwen Cloud Token Plan endpoint | any OpenAI-compatible base URL, for another provider or region |
| `--model NAME` | `deepseek-v4.1-flash` | must be offered by the provider; if it isn't, the script lists the ones that are |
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
| "key rejected" | wrong key, or a key used with the wrong endpoint (Qwen Cloud Token Plan keys only work on the default `--url`) | check the key, or pass the right `--url` |
| Your local `ocr` settings got replaced by CI values | a self-hosted runner set up some other way shares your home folder | add `HOME=<runner folder>/_home` to the runner's `.env` file and restart the runner |
| Jobs wait forever on a self-hosted runner | the machine is off or asleep | wake it; queued jobs then start |

## Other platforms

This covers GitHub only. Open Code Review also has ready-made setups for GitLab CI, Gerrit,
Bitbucket, GitFlic and Codeup in the `examples/` folder of its repo.

The workflow is based on Open Code Review's example `examples/github_actions/ocr-review.yml`
(Apache-2.0).
