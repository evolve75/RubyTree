#!/usr/bin/env bash
#
# Copyright (C) 2026 Anupam Sengupta <anupamsg@gmail.com>
#
# SPDX-License-Identifier: BSD-3-Clause
#
# devspaces-tools.sh - Install the pinned Ruby for an OpenShift Dev Spaces workspace.
#
# The Dev Spaces universal developer image has no Ruby, and no Red Hat image ships
# the version pinned in .ruby-version. This script builds that version from the
# checksum-verified source tarball into /projects/.tools (which survives workspace
# restarts), installs the Bundler version from Gemfile.lock, and links the
# executables into ~/.local/bin. It skips whatever is already present.
#
# Usage:
#   scripts/devspaces-tools.sh          # build if missing, then link (minutes, once)
#   scripts/devspaces-tools.sh --link   # only link an existing build (fast, for postStart)

set -euo pipefail

readonly RUBY_VERSION_PIN="3.4.0"
readonly RUBY_SHA256="068c8523442174bd3400e786f4a6952352c82b1b9f6210fd17fb4823086d3379"
readonly RUBY_URL="https://cache.ruby-lang.org/pub/ruby/3.4/ruby-${RUBY_VERSION_PIN}.tar.gz"

# libyaml headers are not in the image; Ruby's psych extension needs them.
readonly YAML_VERSION="0.2.5"
readonly YAML_SHA256="c642ae9b75fee120b2d96c712538bd2cf283228d2337df2cf2988e3c02678ef4"
readonly YAML_URL="https://pyyaml.org/download/libyaml/yaml-${YAML_VERSION}.tar.gz"

readonly BUNDLER_VERSION_PIN="2.6.9"

readonly TOOLS_DIR="${TOOLS_DIR:-/projects/.tools}"
readonly RUBY_PREFIX="${TOOLS_DIR}/ruby-${RUBY_VERSION_PIN}"
readonly YAML_PREFIX="${TOOLS_DIR}/libyaml-${YAML_VERSION}"
readonly BIN_DIR="${HOME}/.local/bin"
readonly MAKE_JOBS="${MAKE_JOBS:-2}"

link_only=false
if [[ "${1:-}" == "--link" ]]; then
  link_only=true
fi

log() {
  printf 'devspaces-tools: %s\n' "$*"
}

# Download a tarball, verify its SHA-256 and unpack it into a build directory.
fetch_and_unpack() {
  local url="$1" sha256="$2" build_dir="$3"
  local tarball
  tarball="${build_dir}/$(basename "${url}")"
  curl --fail --silent --show-error --location --output "${tarball}" "${url}"
  printf '%s  %s\n' "${sha256}" "${tarball}" | sha256sum --check --quiet
  tar --extract --gzip --file "${tarball}" --directory "${build_dir}"
}

build_libyaml() {
  if [[ -f "${YAML_PREFIX}/include/yaml.h" ]]; then
    log "libyaml ${YAML_VERSION} already present"
    return
  fi
  local build_dir
  build_dir="$(mktemp --directory "${TOOLS_DIR}/build-libyaml.XXXXXX")"
  log "building libyaml ${YAML_VERSION}"
  fetch_and_unpack "${YAML_URL}" "${YAML_SHA256}" "${build_dir}"
  (
    cd "${build_dir}/yaml-${YAML_VERSION}"
    ./configure --prefix="${YAML_PREFIX}" --disable-shared --with-pic >/dev/null
    make --jobs="${MAKE_JOBS}" >/dev/null
    make install >/dev/null
  )
  rm -rf "${build_dir}"
  log "installed libyaml ${YAML_VERSION} into ${YAML_PREFIX}"
}

build_ruby() {
  if [[ -x "${RUBY_PREFIX}/bin/ruby" ]]; then
    log "Ruby ${RUBY_VERSION_PIN} already present"
    return
  fi
  build_libyaml
  local build_dir
  build_dir="$(mktemp --directory "${TOOLS_DIR}/build-ruby.XXXXXX")"
  log "building Ruby ${RUBY_VERSION_PIN} (takes several minutes)"
  fetch_and_unpack "${RUBY_URL}" "${RUBY_SHA256}" "${build_dir}"
  (
    cd "${build_dir}/ruby-${RUBY_VERSION_PIN}"
    ./configure --prefix="${RUBY_PREFIX}" --with-libyaml-dir="${YAML_PREFIX}" \
      --disable-install-doc >/dev/null
    make --jobs="${MAKE_JOBS}" >/dev/null
    make install >/dev/null
  )
  rm -rf "${build_dir}"
  log "installed Ruby ${RUBY_VERSION_PIN} into ${RUBY_PREFIX}"
}

install_bundler() {
  local gem_home="${GEM_HOME:?GEM_HOME must be set (the devfile sets it)}"
  if [[ -x "${gem_home}/bin/bundle" ]] &&
    "${gem_home}/bin/bundle" _"${BUNDLER_VERSION_PIN}"_ --version >/dev/null 2>&1; then
    log "Bundler ${BUNDLER_VERSION_PIN} already present"
    return
  fi
  "${RUBY_PREFIX}/bin/gem" install bundler --version "${BUNDLER_VERSION_PIN}" \
    --no-document >/dev/null
  log "installed Bundler ${BUNDLER_VERSION_PIN} into ${gem_home}"
}

link_tools() {
  mkdir -p "${BIN_DIR}"
  local tool
  for tool in "${RUBY_PREFIX}"/bin/*; do
    ln -sfn "${tool}" "${BIN_DIR}/$(basename "${tool}")"
  done
  # Bundler from GEM_HOME replaces the older one that ships with Ruby.
  for tool in bundle bundler; do
    if [[ -x "${GEM_HOME}/bin/${tool}" ]]; then
      ln -sfn "${GEM_HOME}/bin/${tool}" "${BIN_DIR}/${tool}"
    fi
  done
  log "linked Ruby ${RUBY_VERSION_PIN} and Bundler into ${BIN_DIR}"
}

main() {
  if "${link_only}"; then
    if [[ ! -x "${RUBY_PREFIX}/bin/ruby" ]]; then
      log "Ruby ${RUBY_VERSION_PIN} is not built yet; run the 'install-ruby' command"
      return 1
    fi
    link_tools
    return
  fi
  mkdir -p "${TOOLS_DIR}"
  build_ruby
  install_bundler
  link_tools
  "${BIN_DIR}/ruby" --version
  "${BIN_DIR}/bundle" --version
}

main "$@"
