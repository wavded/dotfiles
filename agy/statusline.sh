#!/usr/bin/env bash
set -euo pipefail

input=$(cat)

eval "$(
  printf '%s' "$input" | jq -r '
    def model_family:
      ((.model.display_name // .model.id // "") | ascii_downcase) as $m |
      if ($m | contains("gemini")) then "gemini"
      elif ($m | contains("claude")) then "claude"
      elif ($m | contains("gpt")) then "gpt"
      else "" end;

    def five_hour_used:
      (model_family) as $fam |
      [
        (.quota // {} | to_entries[])
        | select(.value.remaining_fraction != null and ((.value.disabled // false) | not))
        | select(
            (.key | test("5h|5[-_ ]?hour|five[-_ ]?hour|short"; "i"))
            or (
              (.key | test("week|7d|month"; "i") | not)
              and (.value.reset_in_seconds != null)
              and (.value.reset_in_seconds <= 18000)
            )
          )
      ] as $cands |
      (
        if ($fam != "" and ([ $cands[] | select(.key | ascii_downcase | contains($fam)) ] | length > 0))
        then ([ $cands[] | select(.key | ascii_downcase | contains($fam)) ][0])
        else ($cands[0] // null)
        end
      ) as $pick |
      if $pick == null then ""
      else
        (((1 - $pick.value.remaining_fraction) * 100) | round | if . < 0 then 0 elif . > 100 then 100 else . end | tostring)
      end;

    @sh "dir=\(.workspace.project_dir // .workspace.current_dir // .cwd // "")",
    @sh "in_tok=\(.context_window.total_input_tokens // 0)",
    @sh "out_tok=\(.context_window.total_output_tokens // 0)",
    @sh "ctx_left=\(.context_window.remaining_percentage // 100)",
    @sh "used_5h=\(five_hour_used)",
    @sh "mode=\(.cycle_mode // "")",
    @sh "model_name=\(.model.display_name // .model.id // "")",
    @sh "effort=\(.model.effort // "")",
    @sh "term_width=\(.terminal_width // 0)"
  '
)"

fmt_tokens() {
  local n=$1
  if [ "$n" -ge 1000000 ]; then
    awk -v n="$n" 'BEGIN { printf "%.1fM", n/1000000 }'
  elif [ "$n" -ge 1000 ]; then
    awk -v n="$n" 'BEGIN { printf "%.1fk", n/1000 }'
  else
    printf '%s' "$n"
  fi
}

project=$(basename "${dir:-.}")
branch=""
if [ -n "$dir" ] && [ -d "$dir" ]; then
  branch=$(git -C "$dir" rev-parse --abbrev-ref HEAD 2>/dev/null || true)
fi

in_fmt=$(fmt_tokens "$in_tok")
out_fmt=$(fmt_tokens "$out_tok")
ctx_fmt=$(awk -v c="$ctx_left" 'BEGIN { printf "%.0f%%", c }')

icon_in=""
icon_out=""
icon_win=""
icon_5h=""

stats="${icon_in} ${in_fmt} ${icon_out} ${out_fmt} | ${icon_win} ${ctx_fmt}"
if [ -n "$used_5h" ]; then
  stats="${stats} | ${icon_5h} 5h ${used_5h}%"
fi

if [ -n "$branch" ]; then
  left_plain="${project} (${branch}) | ${stats}"
  left_color=$(printf '\033[34m%s\033[0m \033[35m(%s)\033[0m | %s' \
    "$project" "$branch" "$stats")
else
  left_plain="${project} | ${stats}"
  left_color=$(printf '\033[34m%s\033[0m | %s' \
    "$project" "$stats")
fi

model_str="$model_name"
if [ -n "$model_str" ] && [ -n "$effort" ]; then
  if ! printf '%s' "$model_str" | grep -qi "(${effort})"; then
    model_str="${model_str} (${effort})"
  fi
fi

right_plain=""
right_color=""
if [ -n "$mode" ] && [ -n "$model_str" ]; then
  right_plain="${mode} | ${model_str}"
  right_color=$(printf '\033[36m%s\033[0m | %s' "$mode" "$model_str")
elif [ -n "$mode" ]; then
  right_plain="${mode}"
  right_color=$(printf '\033[36m%s\033[0m' "$mode")
elif [ -n "$model_str" ]; then
  right_plain="${model_str}"
  right_color="${model_str}"
fi

if [ -z "$right_plain" ]; then
  printf '%s\n' "$left_color"
  exit 0
fi

left_len=${#left_plain}
right_len=${#right_plain}
target_width=$((term_width > 4 ? term_width - 2 : 0))
pad=$((target_width - left_len - right_len))

if [ "$pad" -ge 2 ]; then
  printf '%s%*s%s\n' "$left_color" "$pad" "" "$right_color"
else
  printf '%s | %s\n' "$left_color" "$right_color"
fi
