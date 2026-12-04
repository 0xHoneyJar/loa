#!/usr/bin/env bats
# =============================================================================
# readonly-skills-fork.bats — a model-invocable skill that removes Write or Edit
# runs forked, so invoking it cannot strip those tools from the caller (KF-043).
# =============================================================================
# disallowed-tools removes the tools "while this skill is active"; in the main
# conversation they come back only at the next user prompt. In an unattended run
# that is the rest of the run (KF-043, skill-invariants.md "What the harness
# enforces"). With `context: fork` the skill runs in its own subagent, as
# auditing-security already does. `background: false` makes the caller wait for
# the result, which is what a lint, a query or an eval run is for.
#
# INLINE_OK lists skills that must stay inline, with the reason.
#   rtfm-testing: dispatches its tester through the Task tool, and a forked
#   skill's subagent cannot start subagents. Its Edit/NotebookEdit loss stays
#   KF-043 territory.

setup() {
    PROJECT_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
    INLINE_OK=" rtfm-testing "
}

frontmatter() {  # <SKILL.md>: the YAML between the first two --- lines
    awk 'NR==1 && $0=="---"{f=1; next} f && $0=="---"{exit} f' "$1"
}

disallowed() {  # <SKILL.md>: one disallowed tool per line (list or inline form)
    frontmatter "$1" | awk '
        /^disallowed-tools:/ { on=1; sub(/^disallowed-tools:[[:space:]]*/, ""); if (length) { gsub(/[][]/, ""); n=split($0, a, /,[[:space:]]*/); for (i=1;i<=n;i++) if (a[i]!="") print a[i]; on=0 } ; next }
        on && /^[[:space:]]+-[[:space:]]*/ { sub(/^[[:space:]]+-[[:space:]]*/, ""); print; next }
        on && /^[^[:space:]]/ { on=0 }'
}

key() {  # <SKILL.md> <key>: scalar value of a top-level frontmatter key
    frontmatter "$1" | sed -n "s/^$2:[[:space:]]*//p" | head -1
}

strips_write_or_edit() {
    disallowed "$1" | grep -qxE 'Write|Edit'
}

@test "RF-1 every model-invocable skill that removes Write or Edit runs with context: fork (or is listed in INLINE_OK)" {
    bad=()
    for f in "$PROJECT_ROOT"/.claude/skills/*/SKILL.md; do
        s="$(basename "$(dirname "$f")")"
        strips_write_or_edit "$f" || continue
        [ "$(key "$f" disable-model-invocation)" = "true" ] && continue
        [[ "$INLINE_OK" == *" $s "* ]] && continue
        [ "$(key "$f" context)" = "fork" ] || bad+=("$s")
    done
    [ "${#bad[@]}" -eq 0 ] || { echo "runs inline and strips Write/Edit from its caller: ${bad[*]}" >&2; return 1; }
}

@test "RF-2 the forked read-only skills keep their disallowed-tools and wait for the result" {
    for s in eval-running flatline-knowledge validating-construct-manifest; do
        f="$PROJECT_ROOT/.claude/skills/$s/SKILL.md"
        [ "$(key "$f" context)" = "fork" ] || { echo "$s: context is not fork" >&2; return 1; }
        [ "$(key "$f" background)" = "false" ] || { echo "$s: background is not false" >&2; return 1; }
        [ -z "$(key "$f" agent)" ] || { echo "$s: role review must not set agent: (cycle-119 C13a)" >&2; return 1; }
        for t in Write Edit NotebookEdit; do
            disallowed "$f" | grep -qx "$t" || { echo "$s: $t missing from disallowed-tools" >&2; return 1; }
        done
    done
}

@test "RF-3 the parser sees the known cases (guards RF-1 against a silent parse miss)" {
    run disallowed "$PROJECT_ROOT/.claude/skills/rtfm-testing/SKILL.md"
    [[ "$output" == *Edit* ]]
    run disallowed "$PROJECT_ROOT/.claude/skills/reviewing-code/SKILL.md"
    [ "$output" = "NotebookEdit" ]
    [ "$(key "$PROJECT_ROOT/.claude/skills/auditing-security/SKILL.md" context)" = "fork" ]
}
