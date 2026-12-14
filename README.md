# ops-ci-shared

Current version: **v2.11.0**

This repository hosts the CI/CD shell scripts for projects to be deployed into AWS.

This repo was designed to be included into other repo as a git submodule.
After the rollout of `alloy-ch/ops-ci-basics`, the submodule approach was abandoned in favor of GitHub Actions.

## `scripts/ci-deploy.sh`

Deploys the modules in `INFRASTRUCTURE_FOLDERS` (default `infrastructure`) with Ansible, or with CDK for a module with a `package.json` and a `package-lock.json`.

- **Deploy flag:** it deploys only when `/tmp/is_deploy_flag` contains `1`, otherwise it prints why and exits 0. `ci-init.sh` sets the flag in CI. For a local deploy, run `echo 1 > /tmp/is_deploy_flag`.
- **Partial deploys:** Ansible reads `ANSIBLE_RUN_TAGS` and `ANSIBLE_SKIP_TAGS` from the environment, so a tagged playbook can be deployed in part, e.g. `ANSIBLE_RUN_TAGS=api ./ops-ci-shared/scripts/ci-deploy.sh`. The script prints the selection before it starts.
- **Preflight:** before deploying, it checks that Docker and `docker buildx` respond if a module builds images (`build_push_docker_image`). With a tag selection, a problem is only a warning, because the selected tasks may build no image. Then it runs `<module>/preflight.sh`, from the module folder, if the module has an executable one. Use that hook for checks only the repo knows, such as whether its database is reachable. A failing hook stops the deploy before anything is built. All hooks run before the first module deploys, so a hook must not depend on what another module of the same repo creates.
- **Deployment record:** it writes the deployed ref, commit, who, where (`laptop` or the CodeBuild build), the tag selection and the status (`in_progress`, `succeeded`, `failed`) to the SSM parameter `/ops-ci/deployments/<repo>`. While a deployment is running or after it failed, `last_succeeded` keeps the last deployment that succeeded. A failed deployment may still have changed part of the environment. Before deploying, it prints the previous record and warns when it replaces a different ref or when the previous deployment did not finish. PR environments are not recorded. Check what an environment runs with `aws ssm get-parameter --name /ops-ci/deployments/<repo> --query Parameter.Value --output text`.
- **Deploy summary:** at the end, also after a failure or an interruption (`INT`/`TERM`), it writes `summary.json` to `DEPLOY_OUTPUT_DIR` (default `/tmp/ci-deploy/<repo>`) and prints it. The summary holds the deployment record, the data the roles published with `ansible.builtin.set_stats` (e.g. `images` and `stacks` from `ringier.aws_cicd`), the task counts of the play recaps, the failed tasks with their messages, and `warnings` when part of it could not be read. A deploy that stops in the preflight writes no summary, and the one of the previous deploy is removed first. It is built from native Ansible output: `ANSIBLE_SHOW_CUSTOM_STATS=true` and the `ansible.builtin.junit` callback, which is added to the callbacks the module's `ansible.cfg` enables. Next to it are the Ansible log (`ansible.log`) and the JUnit files (`junit/`), which CodeBuild can show as a test report.

## `scripts/ci-github-app-token.sh`

Prints a GitHub App installation token for the repo of the running build, with the permissions given, valid for one hour. It reads the app id and the private key from `<prefix>/app-id` and `<prefix>/app-private-key` in SSM.

With `--all-repos` as the third argument, the token is for all the repos that the app is installed on in the org of the build's repo. The build's repo itself does not have to be one of them. Outside CodeBuild, the script takes the org and repo from the `origin` remote.

`ci-init.sh` (label `no-pr-environment`) and `ci-notify-github-pr-env-link.sh` (PR comment with the URL) use it with the prefix `/ops-ci/github-pr-bot`, so PR environments need no personal access token. The app `alloy-ci-pr-bot` (alloy-ch) has only Pull requests read and write and is installed only on the repos with `ENABLE_PR_ENVIRONMENTS`. Its parameters exist only in the accounts that deploy PR environments (alloy stg). Without them, the label is not checked and no comment is posted; the build still runs.

## `scripts/ci-github-git-auth.sh`

Lets git read the repos of a GitHub App with a token, also through `git@github.com:` and `ssh://git@github.com/` URLs, as `dbt deps`, `uv` and DVC use them. No SSH key is necessary.

```
./ops-ci-shared/scripts/ci-github-git-auth.sh /alloy/devops/github-repo-reader
```

- It gets a token with `ci-github-app-token.sh <prefix> '{"contents":"read"}' --all-repos` and writes it to `GITHUB_APP_TOKEN_FILE` (default `~/.github-app-token`, mode 600).
- In the global git config, it changes the SSH URLs of github.com to HTTPS and adds a credential helper that reads the token file. So the token is not in a URL, a log or the git config. The helper replaces the other credential helpers for `https://github.com`.
- The token is valid for one hour. To get a new one, run the script again.
- The app `alloy-repo-reader` (alloy-ch) has only Contents read. Its parameters are in `/alloy/devops/github-repo-reader` in alloy land, stg and prod.

A Docker build does not see the git config of the build. Give it the token file as a secret, so that the token is not in a layer:

```
docker buildx build --secret id=github_token,src="$HOME/.github-app-token" ...
```

```dockerfile
RUN --mount=type=secret,id=github_token \
    export GIT_CONFIG_COUNT=3 \
      GIT_CONFIG_KEY_0=url.https://github.com/.insteadOf GIT_CONFIG_VALUE_0=git@github.com: \
      GIT_CONFIG_KEY_1=url.https://github.com/.insteadOf GIT_CONFIG_VALUE_1=ssh://git@github.com/ \
      GIT_CONFIG_KEY_2=credential.https://github.com.helper \
      GIT_CONFIG_VALUE_2='!f() { test "$1" = get && printf "username=x-access-token\npassword=%s\n" "$(cat /run/secrets/github_token)"; }; f' \
    && uv sync --frozen && uv run dbt deps
```
