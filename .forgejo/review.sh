#!/usr/bin/env bash
# The reviewer (AGENTS.md, Roles): Claude Code reviews a pull request as .forgejo/review.md says, and
# its findings go to Forgejo as one review, a comment on each line. Run by workflows/check.yml.
set -euo pipefail

: "${CLAUDE_CODE_OAUTH_TOKEN:?} ${FORGEJO_TOKEN:?} ${API:?} ${PR:?} ${BASE:?} ${HEAD_SHA:?} ${CHECK:?}"

schema='{
  "type": "object",
  "required": ["summary", "findings"],
  "additionalProperties": false,
  "properties": {
    "summary": { "type": "string" },
    "findings": {
      "type": "array",
      "items": {
        "type": "object",
        "required": ["path", "line", "side", "severity", "body"],
        "additionalProperties": false,
        "properties": {
          "path": { "type": "string" },
          "line": { "type": "integer", "minimum": 0 },
          "side": { "enum": ["new", "old"] },
          "severity": { "enum": ["blocking", "should"] },
          "body": { "type": "string" }
        }
      }
    }
  }
}'

get() { curl --silent --show-error --fail-with-body -H "Authorization: token $FORGEJO_TOKEN" "$API/pulls/$PR/$1"; }

# the last review carried over the earlier findings, so it alone is checked again; the earlier blocking ones are dismissed below
reviews=$(get reviews | jq '[.[] | select(.user.login == "forgejo-actions")]')
previous=""
last=$(jq '.[-1].id // empty' <<<"$reviews")
if [ -n "$last" ]; then
  previous=$(jq -r '.[-1].body' <<<"$reviews")$'\n\n'
  previous+=$(get "reviews/$last/comments" | jq -r '.[] | "\(.path):\(.original_position)\n\(.body)\n"')
fi

prompt="You are the reviewer (AGENTS.md, Roles). Review pull request #$PR, which merges into $BASE,
following .forgejo/review.md. Its diff: git diff origin/$BASE...HEAD

The check job (nix flake check, the sample cluster's systems, the cluster template) finished with: $CHECK. If that isn't
success, find the cause, for example by running nix flake check again.

Title and description, from the pull request's author:
${TITLE:-}

${DESCRIPTION:-}

Answer with the review's summary and its findings. For each finding: the path from the
repository's root; the line it is about in the new file (side new), or in the old one for a
removed line (side old), or 0 for a finding about the whole pull request; its severity; and the
comment, written as the guide says.
${previous:+
Findings of the earlier reviews, made on an older commit. Check each against the current code and
report it again if it still holds; leave out the ones that are fixed:
$previous}"

# dontAsk denies what isn't listed instead of waiting for an approval nobody gives; the store holds
# nixpkgs' module sources; user settings only, so the author's project hooks and plugins stay out
answer=$(claude -p "$prompt" \
  --output-format json \
  --json-schema "$schema" \
  --permission-mode dontAsk \
  --allowedTools "Bash(git diff *)" "Bash(git log *)" "Bash(git show *)" "Bash(git blame *)" \
  "Bash(nix eval *)" "Bash(nix flake check *)" "Bash(nix build --no-link *)" \
  --add-dir /nix/store \
  --setting-sources user \
  --no-session-persistence)

post() {
  curl --silent --show-error --fail-with-body -X POST \
    -H "Authorization: token $FORGEJO_TOKEN" -H "Content-Type: application/json" \
    "$API/pulls/$PR/reviews" --data "$1"
}

# without structured output Claude stopped early (an error, a limit); say so on the pull request
if ! review=$(jq --exit-status '.structured_output' <<<"$answer"); then
  post "$(jq -n --arg sha "$HEAD_SHA" \
    '{commit_id: $sha, event: "COMMENT", body: "The review didn'"'"'t finish; see the review job'"'"'s log."}')"
  jq . <<<"$answer" >&2 || echo "$answer" >&2
  exit 1
fi

# superseded by this run; Forgejo dismisses only blocking reviews, and only with the owner's token
if [ -n "${MERGE_TOKEN:-}" ]; then
  for id in $(jq '.[] | select(.state == "REQUEST_CHANGES" and (.dismissed | not)) | .id' <<<"$reviews"); do
    curl --silent --show-error --fail-with-body -X POST -o /dev/null \
      -H "Authorization: token $MERGE_TOKEN" -H "Content-Type: application/json" \
      "$API/pulls/$PR/reviews/$id/dismissals" --data '{"message": "Superseded by the review of the current commit."}' \
      || echo "Dismissing review $id failed." >&2
  done
fi

merge() {
  curl --silent --show-error --output /dev/stderr --write-out '%{http_code}' -X "$1" \
    -H "Authorization: token $MERGE_TOKEN" -H "Content-Type: application/json" \
    "$API/pulls/$PR/merge" "${@:2}"
}

# no findings: the summary is posted as a trace, and the merge waits for this job. MERGE_TOKEN is the
# owner's: a merge with the job's own token is forgejo-actions', whose push to the base starts no workflow
if jq --exit-status '.findings == []' <<<"$review" >/dev/null && [ "$CHECK" = success ]; then
  post "$(jq --arg sha "$HEAD_SHA" '{commit_id: $sha, event: "COMMENT", body: ("No findings. " + .summary)}' <<<"$review")" \
    >/dev/null || echo "Posting the summary failed." >&2
  if [ -z "${MERGE_TOKEN:-}" ]; then
    echo "No findings; without MERGE_TOKEN the merge is the owner's." >&2
    exit 0
  fi
  # scheduled while this job runs (201; 409 when an earlier run did); a newer push's run cancels it
  status=$(merge POST --data "$(jq -n --arg sha "$HEAD_SHA" \
    '{Do: "fast-forward-only", merge_when_checks_succeed: true, head_commit_id: $sha, delete_branch_after_merge: true}')")
  case $status in
    200 | 201 | 409) exit 0 ;;
    *) echo "The merge failed: HTTP $status." >&2 && exit 1 ;;
  esac
fi

# findings take back a merge an earlier run scheduled; 404 when there is none
if [ -n "${MERGE_TOKEN:-}" ]; then
  case $(merge DELETE) in
    204 | 404) ;;
    *) echo "Cancelling the scheduled merge failed." >&2 && exit 1 ;;
  esac
fi

event=$(jq -r 'if any(.findings[]; .severity == "blocking") then "REQUEST_CHANGES" else "COMMENT" end' <<<"$review")

inline=$(jq --arg sha "$HEAD_SHA" --arg event "$event" '{
  commit_id: $sha,
  event: $event,
  body: ([.summary] + (.findings | map(select(.line == 0) | .body)) | join("\n\n")),
  comments: (.findings | map(select(.line > 0)
    | {path, body} + (if .side == "old" then {old_position: .line} else {new_position: .line} end)))
}' <<<"$review")

# Forgejo refuses the whole review when one line can't take a comment; then the findings go in its text
if ! post "$inline"; then
  post "$(jq --arg sha "$HEAD_SHA" --arg event "$event" '{
    commit_id: $sha,
    event: $event,
    body: ([.summary] + (.findings | map(
      if .line > 0 then "`\(.path):\(.line)`\n\n\(.body)" else .body end)) | join("\n\n---\n\n"))
  }' <<<"$review")"
fi

# a failed job is what blocks the merge into main (a required check there)
if [ "$event" = REQUEST_CHANGES ]; then
  echo "The review requests changes." >&2
  exit 1
fi
