# syntax=docker/dockerfile:1.4
#
# Shared OpenNebula devcontainer base image.
#
# Published to ghcr.io/aioue/pocket-nebula-base and consumed by each project's
# thin .devcontainer/Dockerfile via `FROM ghcr.io/aioue/pocket-nebula-base:v1`.
# Consumers pin the MAJOR tag so an ordinary rebuild picks up shared fixes with
# no file edit; breaking changes get a new major tag. That relies on consumers
# building with "--pull" (devcontainer.json build.options): without it docker
# reuses the locally cached :v1 indefinitely, even on a rebuild without cache.
#
# The devcontainer.metadata LABEL at the bottom is what makes this behave like
# the `extends` that devcontainer.json still does not have (devcontainers/spec#22).
# Properties declared there are merged with each repo's devcontainer.json, and
# the repo's own file wins on conflict.

# uv is pulled from its own published image rather than curl|sh, so the version
# is pinned and auditable. Declared as a named FROM stage (not an inline
# COPY --from=<url>) specifically so Dependabot's docker ecosystem sees it and
# opens a PR when a new uv is released.
FROM ghcr.io/astral-sh/uv:0.13.13 AS uv

FROM mcr.microsoft.com/devcontainers/base:noble

ARG USERNAME=vscode
ARG USER_HOME_PATH="/home/${USERNAME}"

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Install shared system packages in a single layer.
# DEBIAN_FRONTEND=noninteractive prevents prompts during package installation.
#
# apt package versions are intentionally unpinned: devcontainer rebuilds should
# pick up current packages, and pinning would need ongoing maintenance for no
# meaningful stability benefit in a development container.
#
#   dnsutils        dig/host for DNS troubleshooting (pairs with the explicit
#                   --dns runArgs each consumer sets)
#   netcat-openbsd  nc, for quick TCP/UDP port checks
#   file, xxd       identifying and inspecting unknown/binary files
#   ripgrep         fast search
#   ruby-dev,
#   rubygems        needed to `gem install opennebula-cli` in setup.sh
#   shellcheck      backs the timonwong.shellcheck extension
#   just            task runner; each project's justfile wraps the long
#                   ansible-playbook invocations so flags cannot be mistyped
#   python3         /usr/bin/python3, the interpreter the Ansible venv is built
#                   on and the editor settings pin (was the python feature's job)
#   python3-venv,
#   virtualenv      parity with the old devcontainer python feature
#   python3-argcomplete  register-python-argcomplete for shell-completions.sh
#   gh              GitHub CLI (replaces the devcontainer github-cli feature).
#                   From GitHub's own apt repository, as the feature did and as
#                   https://github.com/cli/cli/blob/trunk/docs/install_linux.md
#                   recommends: Ubuntu's archive copy is frozen at the release
#                   (2.45 on noble) and lags years behind
#
# BuildKit cache mounts keep the downloaded .debs across rebuilds, so editing
# anything below this layer refetches nothing. sharing=locked because apt takes
# its own lock and concurrent builds must not interleave. Note the deliberate
# absence of `apt-get clean` and the /var/lib/apt/lists removal: with a cache
# mount those paths are not part of the image layer, so cleaning them would only
# discard the cache that makes the next build fast.
#
# Disabling docker-clean and writing keep-cache is Docker's documented cache-mount
# pattern (https://docs.docker.com/reference/dockerfile/#example-cache-apt-packages).
# That example leaves the change in place, which is fine for a final image but not
# for a base image: the config would persist into every downstream image, whose
# own `apt-get install` usually has no cache mount, so their .debs would stay in
# their layers. So docker-clean is moved aside rather than deleted, and both
# changes are undone at the end of this RUN. The cache trick then applies only
# inside this build. The `if` keeps it safe if the parent image ever stops
# shipping docker-clean.
#
# The GitHub CLI apt source and its keyring are removed again once gh is
# installed. Left in place, every downstream `apt-get update` would depend on
# cli.github.com being reachable and on that signing key staying valid, for a
# package nobody upgrades through apt inside a devcontainer. The old github-cli
# feature also removed its source after install.
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt/lists,sharing=locked \
    if [ -f /etc/apt/apt.conf.d/docker-clean ]; then \
        mv /etc/apt/apt.conf.d/docker-clean /etc/apt/docker-clean.pocket-nebula-saved; \
    fi \
    && echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' > /etc/apt/apt.conf.d/keep-cache \
    && install -d -m 0755 /etc/apt/keyrings \
    && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
        -o /etc/apt/keyrings/githubcli-archive-keyring.gpg \
    && chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
        > /etc/apt/sources.list.d/github-cli.list \
    && apt-get update \
    && export DEBIAN_FRONTEND=noninteractive \
    && apt-get -y install --no-install-recommends \
        apt-utils \
        curl \
        dialog \
        dnsutils \
        file \
        gh \
        just \
        netcat-openbsd \
        plocate \
        python3 \
        python3-argcomplete \
        python3-venv \
        ripgrep \
        ruby-dev \
        rubygems \
        shellcheck \
        virtualenv \
        xxd \
    && rm -f /etc/apt/sources.list.d/github-cli.list \
        /etc/apt/keyrings/githubcli-archive-keyring.gpg \
    && rm -f /etc/apt/apt.conf.d/keep-cache \
    && if [ -f /etc/apt/docker-clean.pocket-nebula-saved ]; then \
        mv /etc/apt/docker-clean.pocket-nebula-saved /etc/apt/apt.conf.d/docker-clean; \
    fi \
    && rm -rf /tmp/* /var/tmp/*

# uv - a drop-in pip/pipx replacement that resolves and installs an order of
# magnitude faster. setup.sh uses it only for server-version-dependent installs
# (pyone); the static Ansible stack is baked below.
#
# UV_TOOL_BIN_DIR is where uv tool installs and Ansible entry-point symlinks land;
# the shared "ruff.path": ["/usr/local/py-utils/bin/ruff"] setting points here.
# It is the same directory the old devcontainer python feature used for pipx
# binaries, so existing settings and habits keep working. UV_TOOL_DIR holds the
# tool environments themselves (ruff) outside /root, so the vscode user can
# upgrade them.
#
# PATH is set here with Dockerfile ENV, where ${PATH} IS expanded at build time.
# It must never move into the containerEnv metadata below (see the note there).
# This replaces the PATH entry the devcontainer python feature used to add.
#
# UV_NO_PROGRESS stops uv redrawing spinners during container create. Those
# redraws are written to a non-TTY log and overwrote our own setup output, which
# made the create log hard to read and lost several status lines entirely.
ENV UV_TOOL_BIN_DIR=/usr/local/py-utils/bin \
    UV_TOOL_DIR=/usr/local/uv-tools \
    UV_LINK_MODE=copy \
    UV_NO_PROGRESS=1 \
    PATH="/usr/local/py-utils/bin:${PATH}"
COPY --from=uv /uv /usr/local/bin/uv
RUN mkdir -p /usr/local/py-utils/bin /usr/local/uv-tools \
    && chown -R ${USERNAME} /usr/local/py-utils /usr/local/uv-tools \
    && uv --version

# Static Python/Ansible toolchain (ansible, ansible-lint, ruff, pilfer, passlib,
# pytest). pyone and opennebula-cli are installed at container create by setup.sh
# because their versions track the live OpenNebula server.
#
# Versions are deliberately unpinned, as they were when setup.sh installed them,
# and are resolved when this layer builds. Any change above it (the weekly uv
# bump in particular) rebuilds it, which is what moves Ansible forward; a release
# with no such change reuses the cached layer.
#
# The build context is .devcontainer-shared (not image/) so this script is the
# same file that setup.sh runs as its fallback on an older base image.
#
# UV_COMPILE_BYTECODE=1 makes uv write .pyc files at install time, so the image
# ships them and a new container does not spend its first ansible run compiling
# the whole of ansible-core. It is set on this RUN only, not in the script, so
# the setup.sh fallback stays as fast as it can be.
COPY common/install-static-toolchain.sh /usr/local/bin/pocket-nebula-install-static-toolchain.sh
RUN --mount=type=cache,target=/root/.cache/uv,sharing=locked \
    chmod +x /usr/local/bin/pocket-nebula-install-static-toolchain.sh \
    && UV_COMPILE_BYTECODE=1 pocket-nebula-install-static-toolchain.sh \
    && chown -R ${USERNAME} /usr/local/ansible-venv /usr/local/py-utils /usr/local/uv-tools

# Shell environment and persistent bash history.
# Follows the devcontainer guidance at
# https://code.visualstudio.com/remote/advancedcontainers/persist-bash-history
#
# Interactive terminals and agent (non-interactive) shells get SEPARATE history
# files, so an agent's command stream does not pollute the history you page
# through by hand, and vice versa.
#
# Note: tab-completion (Ansible, ruff, and pipx only where a consumer still
# declares the python feature) is deliberately NOT wired into .bashrc here. It is
# installed to /etc/bash_completion.d/ by common/shell-completions.sh instead,
# because some editors, and any devcontainer feature a consumer still declares,
# regenerate ~/.bashrc.
RUN <<SHELL
set -euo pipefail
mkdir -p ${USER_HOME_PATH}/.one
cat <<'HIST_EOF' | tee -a /root/.bashrc ${USER_HOME_PATH}/.bashrc > /dev/null

# Persistent history for interactive shells (not exported - agent shells use their own file)
HISTFILE=/commandhistory/.bash_history_user
HISTSIZE=5000
HISTFILESIZE=5000
HISTCONTROL=ignoredups:erasedups
shopt -s histappend
PROMPT_COMMAND='history -a'
HIST_EOF
mkdir -p /usr/local/etc
cat > /usr/local/etc/devcontainer-bash-env.sh <<'BASH_ENV_EOF'
# Sourced via BASH_ENV for every non-interactive bash process (agent shells).
# Interactive shells skip this entirely and use .bashrc instead.
case $- in *i*) return 0 ;; esac

# Agent shell history (separate from interactive terminals)
HISTFILE=/commandhistory/.bash_history_agent
HISTSIZE=1000
HISTFILESIZE=1000
HISTCONTROL=ignoredups:erasedups

# Load OpenNebula credentials/endpoints if available (written by common/setup.sh).
# This is one of four channels that carry the same env file; the others are
# /etc/profile.d (login shells), ~/.bashrc (interactive non-login) and
# /etc/environment (processes started with a clean environment).
ONE_ENV="${HOME:-/home/vscode}/.config/opennebula/env.sh"
# shellcheck source=/dev/null
[ -f "$ONE_ENV" ] && . "$ONE_ENV"
BASH_ENV_EOF
mkdir -p /commandhistory
touch /commandhistory/.bash_history_user /commandhistory/.bash_history_agent
chown -R ${USERNAME} /commandhistory
SHELL

# ---------------------------------------------------------------------------
# Dev container metadata
# ---------------------------------------------------------------------------
# Merged with each consumer's devcontainer.json by the dev containers spec:
#   mounts       collected as a list (last source wins on conflict)
#   containerEnv last value wins
# Do NOT put PATH in containerEnv below. It is passed to docker run -e literally,
# so ${PATH} is not expanded and /usr/bin disappears; the entrypoint sleep loop
# then fails with "sleep: not found". Ansible entry points are symlinked onto
# /usr/local/py-utils/bin in the bake step above.
#   lifecycle    all collected, image entries run before the repo's own
#   customizations  merging is left to the tool
# The consumer's devcontainer.json is considered last, so it always overrides.
#
# Deliberately NOT here: build, runArgs, features and name, which the spec does
# not support in image metadata. Those are also precisely the site-specific
# settings (DNS resolvers, --env-file, feature selection), so they stay per repo.
#
# Do NOT escape the ${localEnv:HOME} references below as \${...}. Inside a
# single-quoted LABEL value Docker passes ${localEnv:HOME} through verbatim -
# it neither expands it nor objects to the ':' - whereas a backslash is kept
# literally and produces "Invalid \escape", silently breaking the whole label.
# Verified by building both forms and inspecting the result.
# The parent image's own devcontainer.metadata is RESTATED here, because a
# Docker LABEL replaces a key rather than appending to it. Omitting these silently
# dropped `remoteUser: vscode` from mcr.microsoft.com/devcontainers/base, so every
# lifecycle command and terminal ran as root: credentials landed in /root, while
# the BASH_ENV hook and /etc/profile.d looked under the vscode home, and
# ONE_AUTH pointed at a 0600 root-owned file no ordinary user could read.
#
# If the parent adds metadata that matters, restate it here too - inheritance is
# not automatic.
LABEL devcontainer.metadata='[{ \
  "id": "ghcr.io/devcontainers/features/common-utils:2" \
}, { \
  "id": "ghcr.io/devcontainers/features/git:1" \
}, { \
  "remoteUser": "vscode", \
  "containerEnv": { \
    "BASH_ENV": "/usr/local/etc/devcontainer-bash-env.sh", \
    "ANSIBLE_FORCE_COLOR": "1", \
    "PY_COLORS": "1", \
    "FORCE_COLOR": "1", \
    "CLICOLOR_FORCE": "1" \
  }, \
  "mounts": [ \
    "type=bind,source=${localEnv:HOME}/.ssh,target=/home/vscode/.ssh", \
    "type=bind,source=${localEnv:HOME}/.one,target=/home/vscode/.one,readonly", \
    "type=bind,source=${localEnv:HOME}/.ansible-vault,target=/home/vscode/.ansible-vault,readonly" \
  ], \
  "onCreateCommand": "echo Container created, preparing for setup...", \
  "postCreateCommand": ".devcontainer/common/setup.sh", \
  "postStartCommand": ".devcontainer/common/show-opennebula-config.sh", \
  "postAttachCommand": ".devcontainer/common/fix-cursor-python-extensions.sh", \
  "customizations": { \
    "vscode": { \
      "extensions": [ \
        "redhat.ansible", \
        "charliermarsh.ruff", \
        "timonwong.shellcheck", \
        "docker.docker", \
        "DavidAnson.vscode-markdownlint" \
      ], \
      "settings": { \
        "terminal.integrated.defaultProfile.linux": "bash", \
        "files.watcherExclude": { \
          "**/.git/**": true, \
          "**/.ansible/**": true, \
          "**/roles/**/.git/**": true \
        }, \
        "ansible.python.interpreterPath": "/usr/bin/python3", \
        "ansible.validation.lint.enabled": true, \
        "ansible.validation.lint.path": "ansible-lint", \
        "python.languageServer": "None", \
        "python.useEnvironmentsExtension": true, \
        "python.defaultInterpreterPath": "/usr/bin/python3", \
        "[python]": { \
          "editor.formatOnSave": true, \
          "editor.codeActionsOnSave": { \
            "source.fixAll.ruff": "explicit", \
            "source.organizeImports.ruff": "explicit" \
          }, \
          "editor.defaultFormatter": "charliermarsh.ruff" \
        }, \
        "ruff.enable": true, \
        "ruff.lint.enable": true, \
        "ruff.format.enable": true, \
        "ruff.fixAll": true, \
        "ruff.organizeImports": true, \
        "ruff.showSyntaxErrors": true, \
        "ruff.path": ["/usr/local/py-utils/bin/ruff"], \
        "markdownlint.run": "onType", \
        "files.associations": { \
          "*.py": "python", \
          "*.pyi": "python", \
          "*.mdc": "markdown" \
        } \
      } \
    } \
  } \
}]'
