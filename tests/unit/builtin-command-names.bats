#!/usr/bin/env bats
# =============================================================================
# builtin-command-names.bats: Loa commands vs names Claude Code reserves
# =============================================================================
# Claude Code ships a bundled /ship (and /steward) and does not load a
# project's own command or skill of that name while the bundled one is
# available ("A custom /ship or /steward command stopped loading",
# code.claude.com/docs/en/ship-command-troubleshooting). Loa's Golden Path
# /ship is .claude/commands/ship.md, so it needs the documented opt-out,
# `env.CLAUDE_CODE_DISABLE_SHIP = "1"` in .claude/settings.json (Claude Code
# v2.1.331 or later). `ship-local` has no opt-out. Asserts:
#   1. a Loa command or skill named ship or steward has the opt-out set
#   2. no Loa command or skill is named ship-local
# Each check is a function over a root directory, proved against temp trees.

setup() {
    PROJECT_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
    export LC_ALL=C
}

# loa_names <root>: every command file name and skill dir / frontmatter name
loa_names() {
    local root="$1" f
    for f in "$root"/.claude/commands/*.md; do
        [ -e "$f" ] && basename "$f" .md
    done
    for f in "$root"/.claude/skills/*/SKILL.md; do
        [ -e "$f" ] || continue
        basename "$(dirname "$f")"
        awk 'NR==1 && $0!="---"{exit} /^---[[:space:]]*$/{n++; if(n==2) exit; next} n==1' "$f" \
            | sed -n 's/^name:[[:space:]]*"\{0,1\}\([^"]*\)"\{0,1\}[[:space:]]*$/\1/p'
    done
}

# check_reserved <root>: prints each violation, one per line
check_reserved() {
    local root="$1" names optout
    names="$(loa_names "$root" | sort -u)"
    optout="$(jq -r '.env.CLAUDE_CODE_DISABLE_SHIP // ""' "$root/.claude/settings.json" 2>/dev/null || true)"
    if grep -qxE 'ship|steward' <<<"$names" && [ "$optout" != "1" ]; then
        echo "ship/steward defined but .claude/settings.json env.CLAUDE_CODE_DISABLE_SHIP is not \"1\""
    fi
    if grep -qx 'ship-local' <<<"$names"; then
        echo "ship-local is reserved by Claude Code and has no opt-out"
    fi
}

make_tree() {
    local root="$1"
    mkdir -p "$root/.claude/commands" "$root/.claude/skills/deploy"
    printf -- '---\nname: ship\n---\nbody\n' > "$root/.claude/commands/ship.md"
    printf -- '---\nname: deploy-production\n---\nbody\n' > "$root/.claude/skills/deploy/SKILL.md"
}

@test "BN-1 the repository passes: ship/steward carry the opt-out, no ship-local" {
    run check_reserved "$PROJECT_ROOT"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "BN-2 control: a /ship command without the opt-out is flagged" {
    make_tree "$BATS_TEST_TMPDIR/a"
    echo '{}' > "$BATS_TEST_TMPDIR/a/.claude/settings.json"
    run check_reserved "$BATS_TEST_TMPDIR/a"
    [[ "$output" == *"CLAUDE_CODE_DISABLE_SHIP"* ]]
}

@test "BN-3 control: the same tree with the opt-out passes" {
    make_tree "$BATS_TEST_TMPDIR/b"
    echo '{"env":{"CLAUDE_CODE_DISABLE_SHIP":"1"}}' > "$BATS_TEST_TMPDIR/b/.claude/settings.json"
    run check_reserved "$BATS_TEST_TMPDIR/b"
    [ -z "$output" ]
}

@test "BN-4 control: a skill whose frontmatter name is ship-local is flagged" {
    make_tree "$BATS_TEST_TMPDIR/c"
    echo '{"env":{"CLAUDE_CODE_DISABLE_SHIP":"1"}}' > "$BATS_TEST_TMPDIR/c/.claude/settings.json"
    printf -- '---\nname: ship-local\n---\nbody\n' > "$BATS_TEST_TMPDIR/c/.claude/skills/deploy/SKILL.md"
    run check_reserved "$BATS_TEST_TMPDIR/c"
    [[ "$output" == *"ship-local"* ]]
}
