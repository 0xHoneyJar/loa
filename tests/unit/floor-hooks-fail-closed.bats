#!/usr/bin/env bats
# =============================================================================
# floor-hooks-fail-closed.bats — the two floor-hosting PreToolUse registrations
# block the tool call when their command cannot run.
# =============================================================================
# Every hook command is anchored to "$(git rev-parse --show-toplevel)" (#1172).
# Where that root has no .claude/hooks/ (a cwd outside any git repository, or a
# fresh worktree of a submodule install, whose .claude/hooks is gitignored by
# mount-submodule.sh), the command exits 127. Claude Code treats a hook that
# cannot start as a NON-blocking error and runs the tool call, so the floor
# fences (block-destructive-bash.sh hosts FR-1.2b/FR-SZ*; adversarial-review-gate
# is gate:adversarial-review-gate) silently do not run.
#
# "onFailure": "block" (Claude Code >= 2.1.295) makes such a failure block the
# call instead. It is set on the two floor registrations only. Parse failures
# stay fail-open (#1180): hook-guard.sh exits 0 on them, so Claude Code never
# sees a failure. Neither floor script exits with any code but 0 or 2.
#
# FC-1/FC-2 pin the setting; FC-3/FC-4 reproduce the failure it is for;
# FC-5/FC-6 show it adds no block on the normal and #1180 paths.

setup() {
    bats_require_minimum_version 1.5.0   # `run -127` in FC-3/FC-4
    PROJECT_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
    TEMPLATE="$PROJECT_ROOT/.claude/hooks/settings.hooks.json"
    LIVE="$PROJECT_ROOT/.claude/settings.json"
    FLOOR_RE='safety/(block-destructive-bash|adversarial-review-gate)\.sh'
    TMP="$(mktemp -d)"
}

teardown() {
    rm -rf "$TMP"
}

floor_cmd() {  # <settings-file> <script-basename>: the shipped command string
    jq -r --arg s "$2" '.hooks.PreToolUse[].hooks[] | select(.command | endswith("/" + $s)) | .command' "$1"
}

run_hook() {  # <dir> <command> <stdin>: run a shipped command as Claude Code does (shell form)
    (cd "$1" && printf '%s' "$3" | bash --noprofile --norc -c "$2")
}

@test "FC-1 every floor registration sets onFailure: block, in the template and live settings" {
    for f in "$TEMPLATE" "$LIVE"; do
        n=$(jq --arg re "$FLOOR_RE" '[.hooks.PreToolUse[].hooks[] | select(.command | test($re))] | length' "$f")
        [ "$n" -ge 2 ] || { echo "$f: expected >= 2 floor registrations, found $n" >&2; return 1; }
        bad=$(jq -r --arg re "$FLOOR_RE" '.hooks.PreToolUse[].hooks[] | select(.command | test($re)) | select(.onFailure != "block") | .command' "$f")
        [ -z "$bad" ] || { echo "$f: floor registration without onFailure: block: $bad" >&2; return 1; }
    done
}

@test "FC-2 live settings wire every template PreToolUse command with the same onFailure" {
    # live may carry extra registrations (W1 allows it); each template one must match.
    pairs() { jq -c '[.hooks.PreToolUse[].hooks[] | {command, onFailure: (.onFailure // null)}] | unique' "$1"; }
    missing=$(jq -n --argjson t "$(pairs "$TEMPLATE")" --argjson l "$(pairs "$LIVE")" '$t - $l')
    [ "$missing" = "[]" ] || { echo "template registrations absent from live, or with another onFailure: $missing" >&2; return 1; }
}

@test "FC-3 outside any git repository the floor commands cannot start (exit 127)" {
    mkdir -p "$TMP/outside"
    for s in block-destructive-bash.sh adversarial-review-gate.sh; do
        run -127 run_hook "$TMP/outside" "$(floor_cmd "$LIVE" "$s")" '{"tool_name":"Bash","tool_input":{"command":"ls"}}'
        [[ "$output" == *"/.claude/hooks/hook-guard.sh: No such file or directory"* ]]
    done
}

@test "FC-4 in a fresh worktree of a submodule-layout install (.claude/hooks gitignored) the floor commands cannot start (exit 127)" {
    main="$TMP/consumer"
    git init -q "$main"
    git -C "$main" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m init
    printf '.claude/hooks\n.claude/settings.json\n' > "$main/.gitignore"   # as mount-submodule.sh writes it
    git -C "$main" add .gitignore
    git -C "$main" -c user.name=t -c user.email=t@example.invalid commit -q -m ignore
    mkdir -p "$main/.claude"
    cp -R "$PROJECT_ROOT/.claude/hooks" "$main/.claude/hooks"               # the copied, untracked hooks
    input='{"tool_name":"Bash","tool_input":{"command":"ls"}}'
    run run_hook "$main" "$(floor_cmd "$LIVE" block-destructive-bash.sh)" "$input"
    [ "$status" -eq 0 ] || { echo "main checkout: expected 0, got $status: $output" >&2; return 1; }
    for wt in "$TMP/sibling-tree" "$main/.claude/worktrees/nested"; do       # git worktree add / Claude Code's default location
        git -C "$main" worktree add -q --detach "$wt" HEAD
        [ ! -e "$wt/.claude/hooks" ]
        for s in block-destructive-bash.sh adversarial-review-gate.sh; do
            run -127 run_hook "$wt" "$(floor_cmd "$LIVE" "$s")" "$input"
            [[ "$output" == *"$wt/.claude/hooks/hook-guard.sh: No such file or directory"* ]]
        done
    done
}

@test "FC-5 inside the repo the floor commands exit only 0 or 2 (onFailure adds no block on normal input)" {
    b="$(floor_cmd "$LIVE" block-destructive-bash.sh)"
    a="$(floor_cmd "$LIVE" adversarial-review-gate.sh)"
    run run_hook "$PROJECT_ROOT" "$b" '{"tool_name":"Bash","tool_input":{"command":"ls -la"}}'; [ "$status" -eq 0 ]
    run run_hook "$PROJECT_ROOT" "$b" '{"tool_name":"Bash","tool_input":{"command":"rm -rf /"}}'; [ "$status" -eq 2 ]
    run run_hook "$PROJECT_ROOT" "$b" 'not json{'; [ "$status" -eq 0 ]
    run run_hook "$PROJECT_ROOT" "$b" ''; [ "$status" -eq 0 ]
    run run_hook "$PROJECT_ROOT" "$a" '{"tool_name":"Write","tool_input":{"file_path":"src/x.ts","content":"x"}}'; [ "$status" -eq 0 ]
    run run_hook "$PROJECT_ROOT" "$a" 'not json{'; [ "$status" -eq 0 ]
    run run_hook "$PROJECT_ROOT" "$a" ''; [ "$status" -eq 0 ]
    for s in block-destructive-bash adversarial-review-gate; do
        run grep -nE '(^|[^[:alnum:]_])exit[[:space:]]+([13-9]|[0-9]{2,}|"?\$)' "$PROJECT_ROOT/.claude/hooks/safety/$s.sh"
        [ "$status" -eq 1 ] || { echo "$s.sh has an exit code other than 0/2: $output" >&2; return 1; }
    done
}

@test "FC-6 a hook that fails to parse still fails open through hook-guard (#1180 unchanged)" {
    printf 'if then fi (\n' > "$TMP/broken.sh"
    run bash "$PROJECT_ROOT/.claude/hooks/hook-guard.sh" "$TMP/broken.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"failing OPEN"* ]]
}
