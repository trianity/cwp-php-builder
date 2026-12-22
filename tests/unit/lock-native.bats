#!/usr/bin/env bats
# lib/lock.sh against the real filesystem ownership of the machine that
# runs the tests (no fixture stat). The expected outcome is computed
# independently from the real path: if every component up to the state
# directory satisfies the policy, the lock must be held, contended by a
# second process and released; otherwise the probe must name exactly the
# first component that breaks the policy. Nothing is skipped: in an
# environment whose real root is not owned by root (some sandboxes map it
# to another UID), the correct production answer is that refusal.
# Only the lock owner is set to this user, because the test cannot create
# root-owned files; every ancestor still has to be owned by root or by it.

bats_require_minimum_version 1.5.0

setup() {
    load test_helper
    # shellcheck source=lib/util.sh
    source "${CPB_REPO_ROOT}/lib/util.sh"
    # shellcheck source=lib/lock.sh
    source "${CPB_REPO_ROOT}/lib/lock.sh"
    # shellcheck source=lib/host.sh
    source "${CPB_REPO_ROOT}/lib/host.sh"
    cpb_host_init ''
    ME="$(id -u)"
    CPB_LOCK_OWNER="${ME}"
    STATE="${BATS_TEST_TMPDIR}/native-state"
    mkdir -m 0700 "${STATE}"
    (umask 077 && : >"${STATE}/lock")
}

# first_violation <dir>: print "<component>|<reason>" for the first
# component of <dir>'s parent chain that breaks the policy, or nothing.
# Independent of lib/lock.sh: plain stat on the real path.
first_violation() {
    local comp='' part uid mode type sticky=0
    local -a parts
    IFS=/ read -r -a parts <<<"${1#/}"
    for part in / "${parts[@]}"; do
        [[ -n "${part}" ]] || continue
        if [[ "${part}" == / ]]; then comp=/; else comp="${comp%/}/${part}"; fi
        IFS='|' read -r uid mode type < <(command stat -c '%u|%a|%F' -- "${comp}")
        if [[ "${type}" == 'symbolic link' ]]; then
            printf '%s|is a symbolic link\n' "${comp}"
            return
        fi
        [[ "${type}" == directory ]] || {
            printf '%s|is not a directory\n' "${comp}"
            return
        }
        if [[ "${uid}" != 0 && "${uid}" != "${ME}" ]]; then
            printf '%s|is not owned by root\n' "${comp}"
            return
        fi
        if ((sticky)) && [[ "${uid}" != "${ME}" ]]; then
            printf '%s|is in a world-writable directory\n' "${comp}"
            return
        fi
        sticky=0
        if ((8#${mode} & 8#022)); then
            if ((8#${mode} & 8#1000)) && [[ "${comp}" != "$1" ]]; then
                sticky=1
                continue
            fi
            printf '%s|is writable by group or others\n' "${comp}"
            return
        fi
    done
}

@test "lock native: the real ownership of the test path gives the policy's answer" {
    local violation rc=0
    violation="$(first_violation "${STATE%/*}")"
    cpb_lock_probe "${STATE}" || rc=$?
    if [[ -z "${violation}" ]]; then
        [[ "${CPB_LOCK_STATE} ${rc}" == 'held 0' ]] || {
            echo "expected held, got ${CPB_LOCK_STATE} ${rc}: ${CPB_LOCK_DETAIL}" >&2
            return 1
        }
        # real contention from a second process, then release
        run flock -n -E 200 -x "${STATE}/lock" true
        assert_failure 200
        exec {CPB_LOCK_FD}<&-
        run flock -n -E 200 -x "${STATE}/lock" true
        assert_success
    else
        echo "# real path refused at ${violation}" >&3
        [[ "${CPB_LOCK_STATE} ${rc}" == 'unsafe 1' ]] || {
            echo "expected unsafe (${violation}), got ${CPB_LOCK_STATE} ${rc}: ${CPB_LOCK_DETAIL}" >&2
            return 1
        }
        [[ "${CPB_LOCK_DETAIL}" == "${violation%%|*} ${violation#*|}"* ]] || {
            echo "expected detail for ${violation}, got: ${CPB_LOCK_DETAIL}" >&2
            return 1
        }
        [[ -z "${CPB_LOCK_FD}" ]]
    fi
}

@test "lock native: a real group-writable state directory is refused for its own reason" {
    [[ -z "$(first_violation "${STATE%/*}")" ]] || {
        # the chain above is refused first; the previous test asserts that
        cpb_lock_probe "${STATE}" || true
        [[ "${CPB_LOCK_STATE}" == unsafe ]]
        return 0
    }
    chmod 0770 "${STATE}"
    local rc=0
    cpb_lock_probe "${STATE}" || rc=$?
    [[ "${CPB_LOCK_STATE} ${rc}" == 'unsafe 1' ]]
    [[ "${CPB_LOCK_DETAIL}" == "state directory ${STATE} is writable by group or others (mode 770)"* ]]
}
