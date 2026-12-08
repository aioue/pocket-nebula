#!/usr/bin/env bash
# Install the static Python/Ansible toolchain (image bake or setup.sh fallback).
#
# Installs ansible, ansible-lint, passlib, pytest and pilfer into a shared venv,
# and ruff as a uv tool. pyone stays in setup.sh because its version tracks the
# live OpenNebula server.
#
# Two callers:
#   - the base image Dockerfile, as root, which is the normal path
#   - common/setup.sh, as the container user, only when the base image predates
#     the bake layer (the slow path)
set -euo pipefail

SYSTEM_PYTHON="/usr/bin/python3"
ANSIBLE_VENV="/usr/local/ansible-venv"
UV_BIN_DIR="${UV_TOOL_BIN_DIR:-/usr/local/py-utils/bin}"
# UV_TOOL_DIR is used only when the environment already sets it. The baked image
# sets it with Dockerfile ENV, so ruff's tool environment lives outside /root and
# every shell agrees on it. An older image does not, and defaulting it here alone
# would install ruff somewhere a later interactive `uv tool list` or
# `uv tool upgrade` cannot see; left unset, uv uses its own default instead.
UV_TOOL_DIR="${UV_TOOL_DIR:-}"

export UV_TOOL_BIN_DIR="$UV_BIN_DIR"
export UV_LINK_MODE="${UV_LINK_MODE:-copy}"
export UV_NO_PROGRESS="${UV_NO_PROGRESS:-1}"

_run() {
    if [[ "$(id -u)" -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

# The new base image installs python3 with apt. An older image relied on the
# devcontainer python feature for it, so a repo that has already dropped that
# feature reaches the slow path with no system interpreter at all.
if [[ ! -x "$SYSTEM_PYTHON" ]]; then
    echo "${SYSTEM_PYTHON} not found; installing python3 with apt..."
    _run apt-get update -qq
    _run env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends python3
fi
if [[ ! -x "$SYSTEM_PYTHON" ]]; then
    echo "ERROR: ${SYSTEM_PYTHON} not found" >&2
    exit 1
fi

echo "Installing static toolchain (${SYSTEM_PYTHON})..."
# ${UV_TOOL_DIR:+...} expands to nothing when UV_TOOL_DIR is unset (see above),
# so uv's default tool directory is never created or re-owned here.
_run mkdir -p "$ANSIBLE_VENV" "$UV_BIN_DIR" ${UV_TOOL_DIR:+"$UV_TOOL_DIR"}
if [[ "$(id -u)" -ne 0 ]]; then
    # setup.sh fallback: sudo mkdir leaves root-owned parents; uv needs write access.
    _run chown -R "$(id -u):$(id -g)" "$ANSIBLE_VENV" "$UV_BIN_DIR" ${UV_TOOL_DIR:+"$UV_TOOL_DIR"}
fi

# Build the venv on the SYSTEM interpreter, explicitly. Left to its own devices
# uv will happily download and use a managed CPython, which silently gives
# Ansible a different Python from the /usr/bin/python3 that the shared
# "ansible.python.interpreterPath" and "python.defaultInterpreterPath" settings
# pin - so modules would resolve in the editor but not at runtime, or vice versa.
# --python-preference only-system makes that failure mode impossible.
if [[ ! -x "${ANSIBLE_VENV}/bin/python" ]]; then
    uv venv --python "$SYSTEM_PYTHON" --python-preference only-system "$ANSIBLE_VENV"
fi

# One resolution, one venv, everything Ansible-side in it.
echo "Installing ansible, ansible-lint, passlib, pytest, pilfer..."
uv pip install --python "${ANSIBLE_VENV}/bin/python" --python-preference only-system \
    ansible \
    ansible-lint \
    passlib \
    pytest \
    pilfer

# `uv pip install` puts console scripts in the venv's bin/ only, not on PATH
# (unlike `uv tool install`). Symlink them into UV_TOOL_BIN_DIR, which the image
# puts on PATH, so ansible, ansible-lint, ansible-playbook and friends can be run
# without activating the venv.
echo "Linking Ansible entry points into ${UV_BIN_DIR}..."
linked=0
for script in "${ANSIBLE_VENV}"/bin/*; do
    name="$(basename "$script")"
    # Skip the venv's own plumbing - only real entry points should go on PATH.
    case "$name" in
        python|python3|python3.*|activate*|pydoc*|pip|pip3|pip3.*) continue ;;
    esac
    [[ -x "$script" ]] || continue
    _run ln -sf "$script" "${UV_BIN_DIR}/${name}"
    linked=$((linked + 1))
done
echo "Linked ${linked} entry points"

echo "Installing ruff (Python linter and formatter)..."
uv tool install --force --python "$SYSTEM_PYTHON" --python-preference only-system ruff

# Smoke test. sed rather than head, so a closed pipe cannot fail the build
# under pipefail.
echo "Static toolchain install complete"
"${ANSIBLE_VENV}/bin/ansible" --version | sed -n 1p
"${UV_BIN_DIR}/ruff" --version
"${ANSIBLE_VENV}/bin/pilfer" --version
